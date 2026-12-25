import Foundation
import Testing
import DokiCore
@testable import DokiPlayback

@Suite("LocalPackHTTPServer and LAN Relay tests")
struct LocalPackAndRelayTests {
    @Test func localPackServerServesPlaylistAndRangeSegments() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-localpack-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:4
        #EXTINF:4.0,
        seg_0000.ts
        #EXT-X-ENDLIST
        """
        let segment = Data(repeating: 0x47, count: 188 * 2)
        try Data(playlist.utf8).write(to: dir.appendingPathComponent("playlist.m3u8"))
        try segment.write(to: dir.appendingPathComponent("seg_0000.ts"))

        let server = try LocalPackHTTPServer.start(directory: dir, entryRelativePath: "playlist.m3u8")
        defer { server.stop() }

        let (m3u8Data, m3u8Resp) = try await URLSession.shared.data(from: server.entryURL)
        let http1 = try #require(m3u8Resp as? HTTPURLResponse)
        #expect(http1.statusCode == 200)
        #expect(String(data: m3u8Data, encoding: .utf8)?.contains("seg_0000.ts") == true)

        let segURL = server.entryURL.deletingLastPathComponent().appendingPathComponent("seg_0000.ts")
        var req = URLRequest(url: segURL)
        req.setValue("bytes=0-187", forHTTPHeaderField: "Range")
        let (segSlice, segResp) = try await URLSession.shared.data(for: req)
        let http2 = try #require(segResp as? HTTPURLResponse)
        #expect(http2.statusCode == 206)
        #expect(segSlice.count == 188)

        // Path traversal outside pack directory must fail with 403/404.
        let escaped = server.entryURL.deletingLastPathComponent().appendingPathComponent("../manifest.json")
        let (_, escapeResp) = try await URLSession.shared.data(from: escaped)
        let http3 = try #require(escapeResp as? HTTPURLResponse)
        #expect(http3.statusCode >= 400)
    }

    @Test func mediaProxyAllowLANBindsAndServesLocalOrigin() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-lanproxy-origin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let segment = Data(repeating: 0x5A, count: 1024)
        try segment.write(to: dir.appendingPathComponent("video.mp4"))
        let origin = try LocalPackHTTPServer.start(directory: dir, entryRelativePath: "video.mp4")
        defer { origin.stop() }

        let proxy = try MediaProxyServer.start(
            assetURL: origin.entryURL,
            headers: ["Referer": "https://example.com"],
            mediaTypeHint: "mp4",
            allowLANConnections: true
        )
        defer { proxy.stop() }

        if let lanIP = MediaProxyServer.localLANIPAddress() {
            #expect(proxy.localURL.host == lanIP)
        }
        let (fetched, resp) = try await URLSession.shared.data(from: proxy.localURL)
        let http = try #require(resp as? HTTPURLResponse)
        #expect((200...206).contains(http.statusCode))
        #expect(fetched == segment)
    }

    @Test func localPackServerAllowLANBindsAndServesForAirPlay() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-localpack-lan-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let playlist = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg.ts\n#EXT-X-ENDLIST\n"
        let segment = Data(repeating: 0x33, count: 188)
        try Data(playlist.utf8).write(to: dir.appendingPathComponent("playlist.m3u8"))
        try segment.write(to: dir.appendingPathComponent("seg.ts"))

        let server = try LocalPackHTTPServer.start(
            directory: dir,
            entryRelativePath: "playlist.m3u8",
            allowLANConnections: true
        )
        defer { server.stop() }

        if let lanIP = MediaProxyServer.localLANIPAddress() {
            #expect(server.entryURL.host == lanIP)
        }
        let (_, resp) = try await URLSession.shared.data(from: server.entryURL)
        let http = try #require(resp as? HTTPURLResponse)
        #expect(http.statusCode == 200)
    }

    @Test func mediaProxyLoopbackURLRewritesHLSChildURIsToLoopbackEvenWhenAllowLAN() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-loopback-hls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let playlist = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg0.ts\n#EXT-X-ENDLIST\n"
        let segment = Data(repeating: 0x47, count: 188)
        try Data(playlist.utf8).write(to: dir.appendingPathComponent("index.m3u8"))
        try segment.write(to: dir.appendingPathComponent("seg0.ts"))

        let origin = try LocalPackHTTPServer.start(directory: dir, entryRelativePath: "index.m3u8")
        defer { origin.stop() }

        let proxy = try MediaProxyServer.start(
            assetURL: origin.entryURL,
            headers: [:],
            mediaTypeHint: "hls",
            allowLANConnections: true,
            validateHost: { _ in }
        )
        defer { proxy.stop() }

        #expect(proxy.loopbackURL.host == "127.0.0.1")
        let (data, resp) = try await URLSession.shared.data(from: proxy.loopbackURL)
        let http = try #require(resp as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        let rewritten = String(decoding: data, as: UTF8.self)
        let childLine = try #require(rewritten.split(separator: "\n").first { $0.hasPrefix("http://") })
        #expect(childLine.hasPrefix("http://127.0.0.1:"))
        let (segData, segResp) = try await URLSession.shared.data(from: try #require(URL(string: String(childLine))))
        #expect((segResp as? HTTPURLResponse)?.statusCode == 200)
        #expect(segData == segment)
    }

    @Test func parallelRangeTransferCancelsCleanlyWhilePaused() async throws {
        let transfer = ParallelRangeTransfer(maxConcurrency: 2, chunkSize: 64 * 1024)
        transfer.suspendReading()

        let started = Date()
        let task = Task {
            try await transfer.stream(
                startByte: 0,
                endByte: 256 * 1024 - 1,
                fetchChunk: { start, end in
                    Data(repeating: 0xAB, count: Int(end - start + 1))
                },
                onData: { _ in }
            )
        }

        try await Task.sleep(for: .milliseconds(60))
        task.cancel()

        do {
            try await task.value
            Issue.record("Expected CancellationError when cancelling a paused ParallelRangeTransfer")
        } catch is CancellationError {
            #expect(Date().timeIntervalSince(started) < 1.5)
        }
    }
}
