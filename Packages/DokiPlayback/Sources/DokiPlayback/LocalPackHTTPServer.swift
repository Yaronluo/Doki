import Foundation
import Darwin
import DokiCore

/// Loopback static file server for offline HLS packs (`playlist.m3u8` + local segments),
/// since `AVURLAsset` does not load `.m3u8` directly over `file://`.
public final class LocalPackHTTPServer: @unchecked Sendable {
    public let entryURL: URL
    private let rootDirectory: URL
    private let token: String
    private let allowLANConnections: Bool
    private var listenFD: Int32
    private let listenPort: UInt16
    private let queue = DispatchQueue(label: "Doki.local-pack.state")
    private let workQueue = DispatchQueue(label: "Doki.local-pack.work", attributes: .concurrent)
    private var stopped = false

    private init(
        listenFD: Int32,
        port: UInt16,
        rootDirectory: URL,
        entryRelativePath: String,
        token: String,
        allowLANConnections: Bool
    ) {
        self.listenFD = listenFD
        self.listenPort = port
        self.rootDirectory = rootDirectory.standardizedFileURL
        self.token = token
        self.allowLANConnections = allowLANConnections
        let clean = entryRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let host = allowLANConnections ? (MediaProxyServer.localLANIPAddress() ?? "127.0.0.1") : "127.0.0.1"
        self.entryURL = URL(string: "http://\(host):\(port)/p/\(token)/\(clean)")!
    }

    deinit { stop() }

    public static func start(
        directory: URL,
        entryRelativePath: String,
        allowLANConnections: Bool = false
    ) throws -> LocalPackHTTPServer {
        let bound = try bindListener(port: 0, allowLAN: allowLANConnections)
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let server = LocalPackHTTPServer(
            listenFD: bound.fd,
            port: bound.port,
            rootDirectory: directory,
            entryRelativePath: entryRelativePath,
            token: token,
            allowLANConnections: allowLANConnections
        )
        server.startAccepting()
        return server
    }

    private static func bindListener(port: UInt16, allowLAN: Bool = false) throws -> (fd: Int32, port: UInt16) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DirectServiceError("离线本地播放服务无法创建套接字。") }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = allowLAN ? INADDR_ANY : inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw DirectServiceError("离线本地播放服务无法监听端口。")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard named == 0 else { close(fd); throw DirectServiceError("离线本地播放端口不可用。") }
        return (fd, UInt16(bigEndian: actual.sin_port))
    }

    public func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            if listenFD >= 0 {
                shutdown(listenFD, SHUT_RDWR)
                close(listenFD)
                listenFD = -1
            }
        }
    }

    private func rebindListener() -> Bool {
        queue.sync {
            guard !stopped else { return false }
            if listenFD >= 0 {
                shutdown(listenFD, SHUT_RDWR)
                close(listenFD)
                listenFD = -1
            }
            guard let rebound = try? Self.bindListener(port: listenPort, allowLAN: allowLANConnections) else { return false }
            listenFD = rebound.fd
            return true
        }
    }

    private func startAccepting() {
        Thread.detachNewThread { [weak self] in
            while true {
                guard let self else { return }
                let fd = self.queue.sync { self.stopped ? -1 : self.listenFD }
                if fd < 0 { return }
                var addr = sockaddr()
                var len = socklen_t(MemoryLayout<sockaddr>.size)
                let client = accept(fd, &addr, &len)
                if client < 0 {
                    if self.queue.sync(execute: { self.stopped }) { break }
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    if !self.rebindListener() {
                        Thread.sleep(forTimeInterval: 0.2)
                    }
                    continue
                }
                self.workQueue.async { [weak self] in
                    guard let self else {
                        close(client)
                        return
                    }
                    self.handle(client)
                }
            }
        }
    }

    private func handle(_ fd: Int32) {
        defer { close(fd) }
        var noSig: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSig, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while buf.count < 16384 {
            let n = recv(fd, &chunk, chunk.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 { break }
            buf.append(chunk, count: n)
            if buf.range(of: Data("\r\n\r\n".utf8)) != nil { break }
        }
        let header = String(decoding: buf, as: UTF8.self)
        guard let line = header.components(separatedBy: "\r\n").first?.split(separator: " "),
              line.count >= 2 else { return }
        let method = String(line[0]).uppercased()
        guard method == "GET" || method == "HEAD" else { return }
        let rawPath = String(line[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        let prefix = "/p/\(token)/"
        guard rawPath.hasPrefix(prefix) else {
            sendStatus(fd, status: "403 Forbidden")
            return
        }
        let rawRelative = String(rawPath.dropFirst(prefix.count))
        let relative = rawRelative.removingPercentEncoding ?? rawRelative
        let target = rootDirectory.appendingPathComponent(relative).standardizedFileURL
        guard target.path.hasPrefix(rootDirectory.path + "/"),
              let attrs = try? FileManager.default.attributesOfItem(atPath: target.path),
              let fileType = attrs[.type] as? FileAttributeType,
              fileType == .typeRegular,
              let total = (attrs[.size] as? NSNumber)?.int64Value,
              let fileHandle = try? FileHandle(forReadingFrom: target) else {
            sendStatus(fd, status: "404 Not Found")
            return
        }
        defer { try? fileHandle.close() }
        let ext = target.pathExtension.lowercased()
        let contentType: String = switch ext {
        case "m3u8": "application/vnd.apple.mpegurl"
        case "ts": "video/mp2t"
        case "mp4", "m4s": "video/mp4"
        default: "application/octet-stream"
        }

        let rangeHeader = header.components(separatedBy: "\r\n").dropFirst().first {
            $0.lowercased().hasPrefix("range:")
        }
        if let rangeLine = rangeHeader,
           let value = rangeLine.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces),
           value.lowercased().hasPrefix("bytes="),
           let spec = value.dropFirst(6).split(separator: ",", maxSplits: 1).first {
            let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
            if parts.count == 2, total > 0 {
                let start: Int64?
                let end: Int64?
                if parts[0].isEmpty, let suffixLen = Int64(parts[1]), suffixLen > 0 {
                    start = max(0, total - suffixLen)
                    end = total - 1
                } else if let s = Int64(parts[0]), s >= 0, s < total {
                    start = s
                    let rawEnd = parts[1].isEmpty ? (total - 1) : (Int64(parts[1]) ?? (total - 1))
                    end = min(total - 1, max(s, rawEnd))
                } else {
                    start = nil
                    end = nil
                }
                if let start, let end, start <= end {
                    let length = end - start + 1
                    let respHeader = "HTTP/1.1 206 Partial Content\r\nContent-Type: \(contentType)\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(start)-\(end)/\(total)\r\nContent-Length: \(length)\r\nConnection: close\r\n\r\n"
                    guard sendAll(fd, Data(respHeader.utf8)) else { return }
                    if method != "HEAD" {
                        streamRange(from: fileHandle, offset: UInt64(start), length: length, to: fd)
                    }
                    return
                }
            }
            _ = sendAll(fd, Data("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            return
        }

        let respHeader = "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nAccept-Ranges: bytes\r\nContent-Length: \(total)\r\nConnection: close\r\n\r\n"
        guard sendAll(fd, Data(respHeader.utf8)) else { return }
        if method != "HEAD", total > 0 {
            streamRange(from: fileHandle, offset: 0, length: total, to: fd)
        }
    }

    private func streamRange(from handle: FileHandle, offset: UInt64, length: Int64, to fd: Int32) {
        do {
            try handle.seek(toOffset: offset)
        } catch {
            return
        }
        var remaining = length
        let bufferSize = 64 * 1024
        while remaining > 0 {
            let toRead = Int(min(Int64(bufferSize), remaining))
            guard let chunk = try? handle.read(upToCount: toRead), !chunk.isEmpty else { break }
            if !sendAll(fd, chunk) { break }
            remaining -= Int64(chunk.count)
        }
    }

    private func sendStatus(_ fd: Int32, status: String) {
        _ = sendAll(fd, Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
    }

    @discardableResult
    private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                let n = send(fd, base.advanced(by: sent), raw.count - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                sent += n
            }
            return true
        }
    }
}
