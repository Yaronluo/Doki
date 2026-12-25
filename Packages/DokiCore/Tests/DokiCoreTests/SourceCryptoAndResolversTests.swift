import Foundation
import CommonCrypto
import Testing
@testable import DokiCore

struct SourceCryptoAndResolversTests {
    private static func aesEncrypt(
        plaintext: String,
        key: String,
        iv: String? = nil,
        ecb: Bool = false
    ) throws -> Data {
        let input = Data(plaintext.utf8)
        let keyData = Data(key.utf8)
        let ivData = iv.map { Data($0.utf8) }
        var out = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128 * 2)
        var outLen: size_t = 0
        let opts = CCOptions(kCCOptionPKCS7Padding | (ecb ? kCCOptionECBMode : 0))
        let status: CCCryptorStatus = input.withUnsafeBytes { inBuf in
            keyData.withUnsafeBytes { keyBuf in
                if let ivData {
                    return ivData.withUnsafeBytes { ivBuf in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), opts,
                                keyBuf.baseAddress, keyData.count, ivBuf.baseAddress,
                                inBuf.baseAddress, input.count, &out, out.count, &outLen)
                    }
                } else {
                    return CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), opts,
                                   keyBuf.baseAddress, keyData.count, nil,
                                   inBuf.baseAddress, input.count, &out, out.count, &outLen)
                }
            }
        }
        #expect(status == kCCSuccess)
        return Data(out.prefix(outLen))
    }

    private static func makeTSPackets(count: Int, pid: UInt16 = 0x100) -> Data {
        var data = Data()
        for i in 0..<count {
            var pkt = [UInt8](repeating: 0xFF, count: 188)
            pkt[0] = 0x47
            pkt[1] = UInt8((pid >> 8) & 0x1F)
            pkt[2] = UInt8(pid & 0xFF)
            pkt[3] = 0x10 | UInt8(i & 0x0F)
            data.append(contentsOf: pkt)
        }
        return data
    }

    private static func makeSyntheticMP4WithTkhd(width: Int, height: Int) -> Data {
        var box = Data()
        // 16-byte ftyp header
        box.append(contentsOf: [0x00, 0x00, 0x00, 0x10])
        box.append(contentsOf: Array("ftyp".utf8))
        box.append(contentsOf: Array("isom".utf8))
        box.append(contentsOf: [0x00, 0x00, 0x02, 0x00])
        // version 0 tkhd box: 92 bytes total
        var tkhd = [UInt8](repeating: 0, count: 92)
        tkhd[0] = 0; tkhd[1] = 0; tkhd[2] = 0; tkhd[3] = 92
        tkhd[4] = 0x74; tkhd[5] = 0x6B; tkhd[6] = 0x68; tkhd[7] = 0x64 // "tkhd"
        tkhd[8] = 0 // version 0
        // width/height at tkhd + 84 and + 88 (fixed 16.16)
        tkhd[84] = UInt8((width >> 8) & 0xFF)
        tkhd[85] = UInt8(width & 0xFF)
        tkhd[88] = UInt8((height >> 8) & 0xFF)
        tkhd[89] = UInt8(height & 0xFF)
        box.append(contentsOf: tkhd)
        return box
    }

    // MARK: - SourceCrypto

    @Test func sourceCryptoSupportsAES128AES256IVPrefixECBandMD5() throws {
        let plain = "https://cdn.example/stream/1080p/video.mp4?token=abc"
        let iv16 = "1234567890abcdef"
        let key16 = "abcdef1234567890"
        let cipher128 = try Self.aesEncrypt(plaintext: plain, key: key16, iv: iv16)
        #expect(try SourceCrypto.aesCBCDecrypt(base64: cipher128.base64EncodedString(), key: key16, iv: iv16) == plain)

        let key32 = "0123456789abcdef0123456789abcdef"
        let cipher256 = try Self.aesEncrypt(plaintext: plain, key: key32, iv: iv16)
        #expect(try SourceCrypto.aesCBCDecrypt(base64: cipher256.base64EncodedString(), key: key32, iv: iv16) == plain)

        var prefixed = Data(iv16.utf8)
        prefixed.append(cipher128)
        #expect(try SourceCrypto.aesCBCDecryptIVPrefix(base64: prefixed.base64EncodedString(), key: key16) == plain)

        let ecbCipher = try Self.aesEncrypt(plaintext: plain, key: key16, ecb: true)
        #expect(try SourceCrypto.aesECBDecrypt(base64: ecbCipher.base64EncodedString(), key: key16) == plain)

        // Known MD5 vector: md5("Mknacg123321")
        let md5 = SourceCrypto.md5Hex("hello")
        #expect(md5 == "5d41402abc4b2a76b9719d911017c592")
        #expect(md5.count == 32)
    }

    @Test func decodePlayerAaaaHandlesEncryptModesZeroOneTwo() {
        let html0 = #"<script>var player_aaaa={"url":"https:\/\/cdn.example\/a.m3u8","from":"qq","id":42,"encrypt":0};</script>"#
        let p0 = SourceCrypto.decodePlayerAaaa(html0)
        #expect(p0?.url == "https://cdn.example/a.m3u8")
        #expect(p0?.from == "qq")
        #expect(p0?.id == "42")
        #expect(p0?.encrypt == 0)

        let html1 = #"<script>var player_aaaa={"url":"https%3A%2F%2Fcdn.example%2Fb.mp4","from":"ndx","id":"7","encrypt":1};</script>"#
        let p1 = SourceCrypto.decodePlayerAaaa(html1)
        #expect(p1?.url == "https://cdn.example/b.mp4")
        #expect(p1?.from == "ndx")
        #expect(p1?.id == "7")
        #expect(p1?.encrypt == 1)

        let encoded = Data("https%3A%2F%2Fcdn.example%2Fc.m3u8".utf8).base64EncodedString()
        let html2 = "<script>let player_data={\"url\":\"\(encoded)\",\"from\":\"ec\",\"encrypt\":\"2\"};</script>"
        let p2 = SourceCrypto.decodePlayerAaaa(html2)
        #expect(p2?.url == "https://cdn.example/c.m3u8")
        #expect(p2?.rawURL == encoded)
        #expect(p2?.from == "ec")
        #expect(p2?.encrypt == 2)

        // mgnacg-style encrypt:2 keeps raw percent-encoded ciphertext when Base64 is not UTF-8
        let nonUTF8Html = #"<script>var player_aaaa={"url":"th1%2Be8yEL%2Fg%3D","from":"2_","encrypt":2};</script>"#
        let pRaw = SourceCrypto.decodePlayerAaaa(nonUTF8Html)
        #expect(pRaw?.url == "th1%2Be8yEL%2Fg%3D")
        #expect(pRaw?.rawURL == "th1%2Be8yEL%2Fg%3D")
        #expect(pRaw?.encrypt == 2)
    }

    // MARK: - SourceScriptEvaluator

    @Test func scriptEvaluatorRunsTransformTimesOutLoopsAndRejectsErrors() async throws {
        let out = try await SourceScriptEvaluator.evaluate(
            script: "input.split('').reverse().join('')",
            input: "12345"
        )
        #expect(out == "54321")

        await #expect(throws: DirectServiceError.self) {
            _ = try await SourceScriptEvaluator.evaluate(
                script: "while (true) {}",
                input: "x",
                timeoutSeconds: 0.2
            )
        }

        await #expect(throws: DirectServiceError.self) {
            _ = try await SourceScriptEvaluator.evaluate(
                script: "throw new Error('bad')",
                input: "x"
            )
        }
    }

    // MARK: - MPEGTSPrefixStripper

    @Test func prefixStripperHandlesDisguisedPNGsAndMP4Headers() {
        let ts = Self.makeTSPackets(count: 4)
        let pngSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let pngIEND: [UInt8] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]

        // 120B PNG+IEND+TS
        var png120 = Data(pngSig)
        png120.append(Data(repeating: 0xAA, count: 120 - pngSig.count - pngIEND.count))
        png120.append(contentsOf: pngIEND)
        #expect(png120.count == 120)
        #expect(MPEGTSPrefixStripper.stripOffset(in: png120 + ts) == 120)

        // 613B PNG+IEND+TS
        var png613 = Data(pngSig)
        png613.append(Data(repeating: 0xBB, count: 613 - pngSig.count - pngIEND.count))
        png613.append(contentsOf: pngIEND)
        #expect(png613.count == 613)
        #expect(MPEGTSPrefixStripper.stripOffset(in: png613 + ts) == 613)

        // 113B PNG without IEND marker (3x188 sync scan fallback, avoid accidental 0x47 inside padding)
        var png113 = Data(pngSig)
        png113.append(Data(repeating: 0x11, count: 113 - pngSig.count))
        #expect(png113.count == 113)
        #expect(MPEGTSPrefixStripper.stripOffset(in: png113 + ts) == 113)

        // Normal clean TS starts at 0x47 -> nil
        #expect(MPEGTSPrefixStripper.stripOffset(in: ts) == nil)

        // MP4 ftyp + tkhd dimensions
        let mp4 = Self.makeSyntheticMP4WithTkhd(width: 1920, height: 1080)
        #expect(MPEGTSPrefixStripper.isMP4Prefix(mp4))
        let dims = MPEGTSPrefixStripper.extractMP4Dimensions(from: mp4)
        #expect(dims?.width == 1920)
        #expect(dims?.height == 1080)
    }

    // MARK: - Native Resolvers, MirrorUrls, Header Fallback & Cookie Isolation

    private func decodeRule(_ json: String) throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    @Test func sevenSefunPlayerApiResolvesArtPhpStreamWithCookieIsolation() async throws {
        let rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"七色番","searchConfig":{"searchUrl":"https://www.7sefun.top/vodsearch/-------------.html?wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","nativeResolver":"7sefun-player-api","matchVideo":{"cookies":"s7=secret"}}}}"#)
        let http = DirectHTTP { request, _ in
            let url = request.url!
            #expect(url.host == "www.7sefun.top")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if url.path.hasPrefix("/vodplay/") {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "s7=secret")
                return .init(data: Data(#"<script>var player_aaaa={"url":"ndx_abc123","from":"ndx","encrypt":0};</script>"#.utf8), status: 200, url: url)
            }
            #expect(url.path == "/addons/dp/player/art.php")
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            #expect(q?.first(where: { $0.name == "from" })?.value == "ndx")
            #expect(q?.first(where: { $0.name == "id" })?.value == "888")
            #expect(q?.first(where: { $0.name == "url" })?.value == "ndx_abc123")
            return .init(data: Data(#"{"code":200,"url":"https:\/\/cdn.ctyunxs.cn\/ep1.mp4"}"#.utf8), status: 200, url: url)
        }
        let ep = OnlineSourceEpisode(id: "ep", number: 1, title: "01", channel: "ndx", url: URL(string: "https://www.7sefun.top/vodplay/888-2-1.html")!)
        let media = try await OnlineSourceClient(http: http).sefunMediaURL(ep, rule: rule)
        #expect(media.absoluteString == "https://cdn.ctyunxs.cn/ep1.mp4")
    }

    @Test func cyfzResolverSupportsDirectHLSAndECPlayerAESDecryptWithoutLeakingCookies() async throws {
        let rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"次元番","searchConfig":{"searchUrl":"https://www.cyfz.top/index.php/ajax/suggest?mid=1&wd={keyword}","subjectFormatId":"json-path-indexed","channelFormatId":"index-grouped","nativeResolver":"cyfz-player-api","matchVideo":{"cookies":"cy=siteonly"}}}}"#)

        // 1. Direct m3u8 inside player_aaaa
        let httpDirect = DirectHTTP { request, _ in
            #expect(request.url?.host == "www.cyfz.top")
            return .init(data: Data(#"<script>var player_aaaa={"url":"https://ossvod.manzhanw.top/live/ep1.m3u8","from":"cyfunB","encrypt":0};</script>"#.utf8), status: 200, url: request.url!)
        }
        let ep1 = OnlineSourceEpisode(id: "d", number: 1, title: "1", channel: "cyfunB", url: URL(string: "https://www.cyfz.top/watch/1-1-1.html")!)
        let directURL = try await OnlineSourceClient(http: httpDirect).cyfzMediaURL(ep1, rule: rule)
        #expect(directURL.absoluteString == "https://ossvod.manzhanw.top/live/ep1.m3u8")

        // 2. ecPlayer AES-CBC decryption + no cookie forwarded to player.0072233.xyz
        let uid = "990123"
        let key = "2890" + uid + "tB959C"
        let iv = "2F131BE91247866E"
        let targetStream = "https://txmov2.a.yximgs.com/stream/ep1.m3u8"
        let cipherB64 = try Self.aesEncrypt(plaintext: targetStream, key: key, iv: iv).base64EncodedString()
        let httpEC = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "www.cyfz.top" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "cy=siteonly")
                return .init(data: Data(#"<script>var player_aaaa={"url":"CyToken_XYZ","from":"ec","encrypt":0};</script>"#.utf8), status: 200, url: url)
            }
            #expect(url.host == "player.0072233.xyz")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            return .init(data: Data("{\"url\":\"\(cipherB64)\",\"uid\":\"\(uid)\"}".utf8), status: 200, url: url)
        }
        let ecURL = try await OnlineSourceClient(http: httpEC).cyfzMediaURL(ep1, rule: rule)
        #expect(ecURL.absoluteString == targetStream)
    }

    @Test func moonciResolverDecryptsIVPrefixedSessionKeyURL() async throws {
        let rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Moonci","searchConfig":{"searchUrl":"https://www.moonci.com/search/-------------.html?wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","nativeResolver":"moonci-player-api","matchVideo":{"cookies":"mc=secret"}}}}"#)
        let sessionKey = "0123456789abcdef0123456789abcdef" // 32-byte key
        let iv = "abcdefghijklmnop"
        let target = "https://hydownload.pan.wo.cn/video/ep1.mp4"
        let cipher = try Self.aesEncrypt(plaintext: target, key: sessionKey, iv: iv)
        var combined = Data(iv.utf8)
        combined.append(cipher)
        let b64 = combined.base64EncodedString()

        let http = DirectHTTP { request, _ in
            let url = request.url!
            #expect(url.host == "www.moonci.com")
            if url.path == "/player" || url.path.hasPrefix("/player/") {
                let html = """
                <script>
                const sessionKey = "\(sessionKey)";
                const encryptedUrl = "\(b64)";
                </script>
                """
                return .init(data: Data(html.utf8), status: 200, url: url)
            }
            return .init(data: Data(#"<script>var player_aaaa={"url":"MOONCI-TOKEN","from":"wo","encrypt":0};</script>"#.utf8), status: 200, url: url)
        }
        let ep = OnlineSourceEpisode(id: "m", number: 1, title: "01", channel: "main", url: URL(string: "https://www.moonci.com/play/1-1-1/")!)
        let resolved = try await OnlineSourceClient(http: http).moonciMediaURL(ep, rule: rule)
        #expect(resolved.absoluteString == target)
    }

    @Test func lm6ResolverDecryptsYun92cjTokenAndPostsForm() async throws {
        let rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"路漫漫动漫","searchConfig":{"searchUrl":"https://m.lm6.net/index.php/ajax/suggest?mid=1&wd={keyword}","subjectFormatId":"json-path-indexed","channelFormatId":"index-grouped","nativeResolver":"lm6-player-api","matchVideo":{"cookies":"lm=sitecookie"}}}}"#)
        let decryptedToken = "sig_ok_123"
        let encryptedToken = try Self.aesEncrypt(
            plaintext: decryptedToken,
            key: "&_MP&GzFSu8M_jkp",
            iv: "4wcyIgh+#gKDv(RC"
        ).base64EncodedString()

        let http = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "m.lm6.net" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "lm=sitecookie")
                return .init(data: Data(#"<script>var player_aaaa={"url":"lm_vid_1&t=mp4","from":"yunbox","encrypt":0};</script>"#.utf8), status: 200, url: url)
            }
            #expect(url.host == "yun.92cj.com")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if url.path == "/mp4hls" || url.path == "/mp4hls/" {
                let html = """
                var vid = "lm_vid_1";
                var t = "mp4";
                var token = "\(encryptedToken)";
                var act = "geturl";
                var play = "yun";
                $.post("/mp4hls/api.php", {
                """
                return .init(data: Data(html.utf8), status: 200, url: url)
            }
            #expect(url.path == "/mp4hls/api.php")
            #expect(request.httpMethod == "POST")
            let bodyText = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(bodyText.contains("token=sig_ok_123"))
            return .init(data: Data(#"{"url":"https://groupvideo.photo.qq.com/1080p.mp4"}"#.utf8), status: 200, url: url)
        }
        let ep = OnlineSourceEpisode(id: "l", number: 1, title: "01", channel: "line1", url: URL(string: "https://m.lm6.net/play/1-1-1.html")!)
        let resolved = try await OnlineSourceClient(http: http).lm6MediaURL(ep, rule: rule)
        #expect(resolved.absoluteString == "https://groupvideo.photo.qq.com/1080p.mp4")
    }

    @Test func mgnacgResolverReordersMetaKeyMD5AndDecryptsMknvideo() async throws {
        let rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"橘子动漫","searchConfig":{"searchUrl":"https://www.mgnacg.com/index.php/ajax/suggest?mid=1&wd={keyword}","subjectFormatId":"json-path-indexed","channelFormatId":"index-grouped","nativeResolver":"mgnacg-player-api","matchVideo":{"cookies":"mg=siteonly"}}}}"#)
        // digits "312", chars "bac" -> sorted pairs: (1,'a'),(2,'c'),(3,'b') -> "acb"
        let reordered = "acb"
        let digest = SourceCrypto.md5Hex(reordered + "Mknacg123321")
        let iv = String(digest.prefix(16))
        let key = String(digest.dropFirst(16))
        let target = "https://tjdownload.pan.wo.cn/video/stream.mknvideo"
        let cipherB64 = try Self.aesEncrypt(plaintext: target, key: key, iv: iv).base64EncodedString()

        let http = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "www.mgnacg.com" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "mg=siteonly")
                if url.path == "/static/js/playerconfig.js" {
                    return .init(data: Data(#""2_":{"parse":"http:\/\/play.mknacg.top:8585\/cloudplay\/?url="}"#.utf8), status: 200, url: url)
                }
                return .init(data: Data(#"<script>var player_aaaa={"url":"th1%2Be8yEL%2Fg%3D","from":"2_","encrypt":2};</script>"#.utf8), status: 200, url: url)
            }
            #expect(url.host == "play.mknacg.top")
            #expect(url.query == "url=th1%2Be8yEL%2Fg%3D")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            let html = """
            <meta id="now_312"><meta id="now_bac">
            <script>var config={"url":"\(cipherB64)"};</script>
            """
            return .init(data: Data(html.utf8), status: 200, url: url)
        }
        let ep = OnlineSourceEpisode(id: "g", number: 1, title: "01", channel: "1线", url: URL(string: "https://www.mgnacg.com/watch/1-1-1/")!)
        let resolved = try await OnlineSourceClient(http: http).mgnacgMediaURL(ep, rule: rule)
        #expect(resolved.absoluteString == target)
    }

    @Test func dm84AllowsHTTPAndAkiWorksOnDotComMirror() async throws {
        let dm84Rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"DM84","searchConfig":{"searchUrl":"https://dmbus.cc/s----------.html?wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","nativeResolver":"dm84-player-api"}}}"#)
        let dmHttp = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "dmbus.cc" {
                return .init(data: Data(#"<iframe src="https://hhjx.hhplayer.com/index.php?url=s"></iframe>"#.utf8), status: 200, url: url)
            }
            if url.path == "/api/parse" {
                return .init(data: Data(#"{"url":"http://p2-live.inkwai.com/live/stream.m3u8"}"#.utf8), status: 200, url: url)
            }
            return .init(data: Data(#"window.__HHJX_BOOTSTRAP__={"url":"s","t":1,"key":"k"};"#.utf8), status: 200, url: url)
        }
        let dmURL = try await OnlineSourceClient(http: dmHttp).dm84MediaURL(
            .init(id: "1", number: 1, title: "1", channel: "1", url: URL(string: "https://dmbus.cc/p/1-1-1.html")!),
            rule: dm84Rule
        )
        #expect(dmURL.absoluteString == "http://p2-live.inkwai.com/live/stream.m3u8")

        let akiRule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"AkiAnime","searchConfig":{"searchUrl":"https://www.akianime.cc/bgmsearch/{keyword}-------------.html","mirrorUrls":["https://www.akianime.com"],"subjectFormatId":"a","selectorSubjectFormatA":{"selectLists":"a"},"channelFormatId":"index-grouped","nativeResolver":"aki-player-api"}}}"#)
        let akiHttp = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "www.akianime.cc" {
                throw DirectServiceError("DNS failed", kind: .dns)
            }
            if url.host == "www.akianime.com" {
                if url.path.hasPrefix("/bgmsearch/") {
                    return .init(data: Data(#"<a href="/bgmdetail/9.html">Test</a>"#.utf8), status: 200, url: url)
                }
                if url.path == "/static/js/playerconfig.js" {
                    return .init(data: Data(#""aki":{"parse":"https://parse.example/?url="}"#.utf8), status: 200, url: url)
                }
                return .init(data: Data(#"<script>player_aaaa={"url":"vid","from":"aki","encrypt":0};</script>"#.utf8), status: 200, url: url)
            }
            if url.path == "/api_config.php" {
                return .init(data: Data(#"{"url":"https://cdn.example/aki.mp4"}"#.utf8), status: 200, url: url)
            }
            return .init(data: Data(#""time":"1","key":"k""#.utf8), status: 200, url: url)
        }
        let akiClient = OnlineSourceClient(http: akiHttp)
        let subjects = try await akiClient.search("Test", rule: akiRule)
        #expect(subjects.first?.url.host == "www.akianime.com")
        let akiURL = try await akiClient.akiMediaURL(
            .init(id: "a", number: 1, title: "01", channel: "1", url: URL(string: "https://www.akianime.com/bgmplay/9-1-1.html")!),
            rule: akiRule
        )
        #expect(akiURL?.absoluteString == "https://cdn.example/aki.mp4")
    }

    @Test func resolveFallsBackOnHTTP400RefererRejectionAndSniffsOctetStreamMP4() async throws {
        let rule = try decodeRule(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"S","searchConfig":{"searchUrl":"https://site.example/search?wd={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","matchVideo":{"matchVideoUrl":"\\.mknvideo","addHeadersToVideo":{"referer":"https://site.example/"}}}}}"#)
        let mp4Bytes = Self.makeSyntheticMP4WithTkhd(width: 1920, height: 1080) + Data(repeating: 0, count: 64)
        let http = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "site.example" {
                return .init(data: Data(#"<script>var player_aaaa={"url":"https://cdn.wo.example/file/clip.mknvideo","encrypt":0};</script>"#.utf8), status: 200, url: url)
            }
            // CDN returns HTTP 400 when Referer is present; accepts without Referer and responds application/octet-stream
            if request.value(forHTTPHeaderField: "Referer") != nil {
                return .init(data: Data(), status: 400, headers: ["content-type": "text/plain"], url: url)
            }
            if request.httpMethod == "HEAD" {
                return .init(data: Data(), status: 200, headers: ["content-type": "application/octet-stream", "content-length": "753000000"], url: url)
            }
            return .init(
                data: mp4Bytes,
                status: 206,
                headers: [
                    "content-type": "application/octet-stream",
                    "content-range": "bytes 0-\(mp4Bytes.count - 1)/753000000",
                ],
                url: url
            )
        }
        let client = OnlineSourceClient(http: http)
        let ep = OnlineSourceEpisode(id: "ep", number: 1, title: "1", channel: "main", url: URL(string: "https://site.example/play/1")!)
        let resolved = try await client.resolve(ep, rule: rule)
        #expect(resolved.mediaType == "mp4")
        #expect(resolved.requiresProxy)
        #expect(resolved.headers["Referer"] == nil)

        let probed = try await client.probe(resolved)
        #expect(probed.probe?.height == 1080)
        #expect(probed.probe?.contentLength == 753_000_000)
        #expect(probed.probe?.mediaHost == "cdn.wo.example")
        #expect(probed.requiresProxy)
    }

    // MARK: - Smart Selection Window & Multi-Channel Comparison

    @Test func coordinatorWaitsForTier0CleanMP4OverFastTier2AdHost() async throws {
        let fastBadRule = try decodeRule(#"{"stableID":"doki-maintained-fastbad","factoryId":"web-selector","version":2,"arguments":{"name":"FastBad","tier":2,"searchConfig":{"searchUrl":"https://bad.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#)
        let slowCleanRule = try decodeRule(#"{"stableID":"doki-maintained-slowgood","factoryId":"web-selector","version":2,"arguments":{"name":"SlowClean","tier":0,"searchConfig":{"searchUrl":"https://good.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#)

        let mp4Bytes = Self.makeSyntheticMP4WithTkhd(width: 1920, height: 1080)
        let http = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "bad.example" {
                switch url.path {
                case "/search": return .init(data: Data("<a href='/s'>Show</a>".utf8), status: 200, url: url)
                case "/s": return .init(data: Data("<a href='/p'>第1话</a>".utf8), status: 200, url: url)
                default: return .init(data: Data("<video src='https://hn.bfvvs.com/ad/index.m3u8'></video>".utf8), status: 200, url: url)
                }
            }
            if url.host == "hn.bfvvs.com" {
                if url.path.hasSuffix(".m3u8") {
                    return .init(data: Data("#EXTM3U\n#EXTINF:5,\nseg.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: url)
                }
                return .init(data: Data(repeating: 0x47, count: 512), status: 200, url: url)
            }
            if url.host == "good.example" {
                if url.path == "/search" {
                    // Slower than fastBad (~1.4s), well inside 2.8s window
                    try await Task.sleep(for: .milliseconds(1300))
                    return .init(data: Data("<a href='/s'>Show</a>".utf8), status: 200, url: url)
                }
                if url.path == "/s" { return .init(data: Data("<a href='/p'>第1话</a>".utf8), status: 200, url: url) }
                return .init(data: Data("<video src='https://clean.cdn.example/hd.mp4'></video>".utf8), status: 200, url: url)
            }
            return .init(
                data: mp4Bytes,
                status: 206,
                headers: ["content-type": "video/mp4", "content-range": "bytes 0-\(mp4Bytes.count - 1)/700000000"],
                url: url
            )
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
            titles: ["Show"],
            number: 1,
            rules: [fastBadRule, slowCleanRule]
        )
        #expect(result.candidate.rule.id == slowCleanRule.id)
    }

    @Test func resolveBestComparesMultipleChannelsAndPicksCleanHighQualityTab() async throws {
        let rule = try decodeRule(#"{"stableID":"doki-maintained-multi","factoryId":"web-selector","version":2,"arguments":{"name":"Multi","tier":0,"searchConfig":{"searchUrl":"https://multi.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"index-grouped","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatFlattened":{"selectChannelNames":"span.ch","selectEpisodeLists":"ul.ep","selectEpisodesFromList":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#)
        let mp4Bytes = Self.makeSyntheticMP4WithTkhd(width: 1920, height: 1080)
        let http = DirectHTTP { request, _ in
            let url = request.url!
            switch url.host {
            case "multi.example":
                switch url.path {
                case "/search":
                    return .init(data: Data("<a href='/show'>Show</a>".utf8), status: 200, url: url)
                case "/show":
                    let html = """
                    <span class="ch">lmm</span><span class="ch">ndx</span>
                    <ul class="ep"><li><a href="/p-broken">第1话</a></li></ul>
                    <ul class="ep"><li><a href="/p-hd">第1话</a></li></ul>
                    """
                    return .init(data: Data(html.utf8), status: 200, url: url)
                case "/p-broken":
                    return .init(data: Data("<div>broken</div>".utf8), status: 200, url: url)
                default:
                    return .init(data: Data("<video src='https://cdn.clean.example/full.mp4'></video>".utf8), status: 200, url: url)
                }
            default:
                return .init(
                    data: mp4Bytes,
                    status: 206,
                    headers: ["content-type": "video/mp4", "content-range": "bytes 0-\(mp4Bytes.count - 1)/473000000"],
                    url: url
                )
            }
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
            titles: ["Show"],
            number: 1,
            rules: [rule]
        )
        #expect(result.candidate.episode.channel == "ndx")
        #expect(result.asset.probe?.height == 1080)
    }

    @Test func sourceSelectionPreferencesDecodesLegacyJSONWithoutDemotedMediaHosts() throws {
        let legacyJSON = #"{"orderedRuleIDs":["a"],"resolution":"highest","channel":"chineseSubtitle"}"#
        let prefs = try JSONDecoder().decode(SourceSelectionPreferences.self, from: Data(legacyJSON.utf8))
        #expect(prefs.orderedRuleIDs == ["a"])
        #expect(prefs.resolution == .highest)
        #expect(prefs.channel == .chineseSubtitle)
        #expect(prefs.demotedMediaHosts.isEmpty)
    }
}
