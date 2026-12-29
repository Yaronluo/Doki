import Foundation
import Darwin
import CoreImage
import UIKit
import DokiCore
import DokiDanmaku
import DokiAI
import DokiAppCore

/// Lightweight LAN HTTP server & phone-companion web page (#32, #23) so users
/// can type long searches, paste Bangumi/TMDB/Dandanplay tokens, import danmaku
/// regex/source rules, or download/restore backups & diagnostics from a phone browser.
@MainActor
final class LocalWebRemoteServer {
    static let shared = LocalWebRemoteServer()

    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private(set) var token: String = ""
    private var acceptQueue = DispatchQueue(label: "Doki.web-remote.accept")
    private var workerQueue = DispatchQueue(label: "Doki.web-remote.work", attributes: .concurrent)
    private weak var appModel: AppModel?

    var isRunning: Bool { listenFD >= 0 && port > 0 }

    var baseURLString: String? {
        guard isRunning else { return nil }
        let host = Self.localLANIPAddress() ?? "127.0.0.1"
        return "http://\(host):\(port)/?t=\(token)"
    }

    func start(model: AppModel) {
        appModel = model
        if isRunning {
            model.webRemoteServerRunning = true
            model.webRemoteURLString = baseURLString
            return
        }
        token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var bound = false
        for candidatePort in [UInt16(8787), UInt16(0)] {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = candidatePort.bigEndian
            addr.sin_addr = in_addr(s_addr: INADDR_ANY)
            let result = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if result == 0 {
                bound = true
                break
            }
        }
        guard bound, Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            return
        }
        var actual = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &len)
            }
        }
        listenFD = fd
        port = UInt16(bigEndian: actual.sin_port)
        model.webRemoteServerRunning = true
        model.webRemoteURLString = baseURLString

        let expectedToken = token
        acceptQueue.async { [weak self] in
            while let self, fd >= 0 {
                var clientAddr = sockaddr_in()
                var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        Darwin.accept(fd, sa, &addrLen)
                    }
                }
                if clientFD < 0 {
                    if errno == EINTR { continue }
                    break
                }
                self.workerQueue.async {
                    self.handleConnection(clientFD, expectedToken: expectedToken)
                }
            }
        }
    }

    func stop(model: AppModel? = nil) {
        if listenFD >= 0 {
            Darwin.shutdown(listenFD, SHUT_RDWR)
            Darwin.close(listenFD)
            listenFD = -1
        }
        port = 0
        (model ?? appModel)?.webRemoteServerRunning = false
        (model ?? appModel)?.webRemoteURLString = nil
    }

    static func qrCodeImage(for text: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func localLANIPAddress() -> String? {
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
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let ok = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
            if ok == 0 {
                let ip = String(cString: hostname)
                let name = String(cString: iface.pointee.ifa_name)
                if name == "en0" || name == "en1" { return ip }
                if fallback == nil { fallback = ip }
            }
        }
        return fallback
    }

    private nonisolated func handleConnection(_ fd: Int32, expectedToken: String) {
        defer { Darwin.close(fd) }
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        var headerEnd: Range<Data.Index>?
        while buffer.count < 2 * 1024 * 1024 {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(contentsOf: chunk[0..<n])
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                headerEnd = range
                break
            }
        }
        guard let headerEnd else { return }
        let headerString = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
        let lines = headerString.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let requestLine = lines.first?.split(separator: " "), requestLine.count >= 2 else { return }
        let method = String(requestLine[0]).uppercased()
        let rawTarget = String(requestLine[1])
        let comps = URLComponents(string: rawTarget)
        let path = comps?.path ?? "/"
        let queryToken = comps?.queryItems?.first(where: { $0.name == "t" })?.value

        var contentLength = 0
        var headerToken: String?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let k = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let v = parts[1].trimmingCharacters(in: .whitespaces)
            if k == "content-length", let n = Int(v) { contentLength = min(n, 4 * 1024 * 1024) }
            if k == "x-doki-token" { headerToken = v }
        }
        var body = Data(buffer[headerEnd.upperBound...])
        while body.count < contentLength {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            body.append(contentsOf: chunk[0..<n])
        }
        if body.count > contentLength { body = body.prefix(contentLength) }

        if path == "/" && method == "GET" {
            guard queryToken == expectedToken else {
                send(fd, status: "403 Forbidden", contentType: "text/plain; charset=utf-8", body: Data("缺少有效配对令牌。".utf8))
                return
            }
            send(fd, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(Self.companionHTML(token: expectedToken).utf8))
            return
        }

        guard headerToken == expectedToken || queryToken == expectedToken else {
            sendJSON(fd, status: "403 Forbidden", payload: ["ok": false, "error": "Unauthorized token"])
            return
        }

        final class ReplyBox: @unchecked Sendable {
            var status = "200 OK"
            var contentType = "application/json; charset=utf-8"
            var data = Data("{\"ok\":true}".utf8)
        }
        let box = ReplyBox()
        let response = DispatchSemaphore(value: 0)

        Task { @MainActor [weak self] in
            defer { response.signal() }
            guard let self, let model = self.appModel else {
                box.status = "503 Service Unavailable"
                box.data = Data("{\"ok\":false,\"error\":\"App unavailable\"}".utf8)
                return
            }
            let result = await self.processAPI(method: method, path: path, body: body, model: model)
            box.status = result.0
            box.contentType = result.1
            box.data = result.2
        }
        response.wait()
        send(fd, status: box.status, contentType: box.contentType, body: box.data)
    }

    func processAPI(method: String, path: String, body: Data, model: AppModel) async -> (String, String, Data) {
        func json(_ obj: [String: Any], status: String = "200 OK") -> (String, String, Data) {
            let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
            return (status, "application/json; charset=utf-8", data)
        }
        let bodyObj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]

        switch (method, path) {
        case ("GET", "/api/status"):
            return json([
                "ok": true,
                "version": model.appVersion,
                "bangumiSignedIn": model.isBangumiSignedIn,
                "tmdbConfigured": model.tmdbConfigurationState.isConfigured,
                "danmakuConfigured": model.danmakuConfigurationState.isConfigured,
                "aiConfigured": model.ai.isActiveProviderReady,
                "aiProvider": model.ai.activeProfile.providerKind.displayName,
                "ruleCount": model.onlineRules.count,
                "diagnosticCount": model.playbackDiagnostics.count,
                "port": Int(port),
            ])

        case ("POST", "/api/ai-config"):
            let providerRaw = (bodyObj["provider"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !providerRaw.isEmpty,
               let kind = AIProviderKind(rawValue: providerRaw),
               kind != .appleFoundation {
                model.ai.selectProvider(kind)
            } else if model.ai.activeProfile.providerKind == .appleFoundation {
                model.ai.selectProvider(.deepseek)
            }
            let baseURL = (bodyObj["baseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let modelID = (bodyObj["modelID"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !baseURL.isEmpty || !modelID.isEmpty {
                model.ai.updateActiveProfile { profile in
                    if !baseURL.isEmpty { profile.baseURL = baseURL }
                    if !modelID.isEmpty { profile.modelID = modelID }
                }
            }
            let apiKey = (bodyObj["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !apiKey.isEmpty {
                if let err = model.ai.saveAPIKey(apiKey, for: model.ai.activeProfile) {
                    return json(["ok": false, "error": err], status: "400 Bad Request")
                }
            }
            if let v = bodyObj["aiSearchEnabled"] as? Bool { model.ai.aiSearchEnabled = v }
            if let v = bodyObj["autoTranslate"] as? Bool { model.ai.autoTranslateForeignMetadata = v }
            if let v = bodyObj["watchAlong"] as? Bool { model.ai.watchAlongBubblesEnabled = v }
            model.showToast("手机助手已更新 AI 配置（\(model.ai.activeProfile.providerKind.displayName)）")
            return json([
                "ok": true,
                "provider": model.ai.activeProfile.providerKind.displayName,
                "model": model.ai.activeProfile.modelID,
                "ready": model.ai.isActiveProviderReady,
            ])

        case ("POST", "/api/ai-test"):
            await model.ai.testActiveConnection()
            if let result = model.ai.connectionResult {
                return json([
                    "ok": result.ok,
                    "latencyMs": result.latencyMs,
                    "detail": result.detail,
                    "provider": model.ai.activeProfile.providerKind.displayName,
                    "model": model.ai.activeProfile.modelID,
                ])
            }
            return json(["ok": false, "detail": "未能完成连通性测试"], status: "500 Internal Server Error")

        case ("POST", "/api/ai-ask"):
            let question = (bodyObj["question"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty else {
                return json(["ok": false, "error": "提问内容为空"], status: "400 Bad Request")
            }
            guard model.ai.isActiveProviderReady else {
                return json(["ok": false, "error": "电视端尚未配置 AI 模型"], status: "400 Bad Request")
            }
            model.ai.sendMessage(question, pageContext: model.ai.activePageContext)
            let targetMessageID = model.ai.messages.last(where: { $0.role == .assistant })?.id ?? ""
            model.showToast("已收到手机提问：\(String(question.prefix(24)))")
            return json([
                "ok": true,
                "sent": question,
                "messageId": targetMessageID,
                "status": model.ai.isStreaming ? "streaming" : "completed",
            ])

        case ("GET", "/api/ai-latest"):
            let lastUser = model.ai.messages.last(where: { $0.role == .user })?.visibleText ?? ""
            guard let msg = model.ai.messages.last(where: { $0.role == .assistant }) else {
                return json([
                    "ok": true,
                    "status": "idle",
                    "persona": model.ai.activePersona.name,
                    "question": lastUser,
                    "answer": "",
                ])
            }
            let isLive = model.ai.activeStream.messageID == msg.id && msg.state == .streaming
            let rawAnswer = isLive ? model.ai.activeStream.content : msg.visibleText
            let cleanAnswer = AIProtocolMarkupSanitizer.stripInternalToolMarkup(
                AIInlineThinkTagSplitter.stripThinkTags(rawAnswer)
            )
            let stateLabel: String
            var errorText = ""
            switch msg.state {
            case .streaming:
                stateLabel = "streaming"
            case .completed:
                stateLabel = "completed"
            case .cancelled:
                stateLabel = "cancelled"
            case .failed(let err):
                stateLabel = "failed"
                errorText = err
            }
            return json([
                "ok": true,
                "messageId": msg.id,
                "status": stateLabel,
                "persona": model.ai.activePersona.name,
                "question": lastUser,
                "toolStatus": isLive ? (model.ai.activeStream.activeToolStatus ?? "") : "",
                "answer": cleanAnswer,
                "error": errorText,
            ])

        case ("POST", "/api/search"):
            let query = (bodyObj["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return json(["ok": false, "error": "关键词为空"], status: "400 Bad Request") }
            model.searchQuery = query
            model.selectedTab = .search
            model.showToast("手机助手已推送搜索：\(query)")
            return json(["ok": true])

        case ("POST", "/api/credentials"):
            do {
                if let bgm = bodyObj["bangumiToken"] as? String, !bgm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try await model.importBangumiToken(bgm.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                if let tmdb = bodyObj["tmdbToken"] as? String, !tmdb.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try model.saveTMDBToken(tmdb)
                }
                let appID = bodyObj["danmakuAppId"] as? String ?? ""
                let secret = bodyObj["danmakuSecret"] as? String ?? ""
                if !appID.isEmpty || !secret.isEmpty {
                    try model.saveDanmakuCredentials(appID: appID, secret: secret)
                }
                model.showToast("手机助手已更新凭据")
                return json(["ok": true])
            } catch {
                return json(["ok": false, "error": error.localizedDescription], status: "400 Bad Request")
            }

        case ("POST", "/api/rules/import"):
            do {
                let raw = (bodyObj["json"] as? String).map { Data($0.utf8) } ?? body
                let report = try model.importCustomOnlineRules(from: raw)
                model.showToast("已导入自定义片源规则：新增 \(report.added) 条、更新 \(report.updated) 条")
                return json(["ok": true, "imported": report.total, "added": report.added, "updated": report.updated])
            } catch {
                return json(["ok": false, "error": error.localizedDescription], status: "400 Bad Request")
            }

        case ("POST", "/api/regex/import"):
            do {
                let raw = (bodyObj["json"] as? String) ?? String(decoding: body, as: UTF8.self)
                let rules = try DanmakuRegexRule.importJSON(raw)
                model.danmakuPreferences.regexRules = rules
                model.showToast("已导入 \(rules.count) 条弹幕正则规则")
                return json(["ok": true, "count": rules.count])
            } catch {
                return json(["ok": false, "error": error.localizedDescription], status: "400 Bad Request")
            }

        case ("GET", "/api/backup"):
            do {
                let data = try model.exportFullBackupData()
                return ("200 OK", "application/json; charset=utf-8", data)
            } catch {
                return json(["ok": false, "error": error.localizedDescription], status: "500 Internal Server Error")
            }

        case ("POST", "/api/backup"):
            do {
                try model.importFullBackupData(body)
                return json(["ok": true])
            } catch {
                return json(["ok": false, "error": error.localizedDescription], status: "400 Bad Request")
            }

        case ("GET", "/api/diagnostics"):
            return ("200 OK", "text/plain; charset=utf-8", Data(model.exportDiagnosticsText().utf8))

        default:
            return json(["ok": false, "error": "Not found"], status: "404 Not Found")
        }
    }

    private nonisolated func sendJSON(_ fd: Int32, status: String, payload: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        send(fd, status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    private nonisolated func send(_ fd: Int32, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        var packet = Data(header.utf8)
        packet.append(body)
        packet.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            var sent = 0
            while sent < packet.count {
                let n = Darwin.write(fd, base.advanced(by: sent), packet.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    nonisolated static func companionHTML(token: String) -> String {
        """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Doki TV 手机输入与备份助手</title>
        <style>
        body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;max-width:680px;margin:24px auto;padding:0 16px;background:#121316;color:#f3f4f6}
        h1{font-size:22px;margin-bottom:4px}p.sub{color:#9ca3af;font-size:13px;margin-top:0}
        section{background:#1c1e24;border-radius:14px;padding:16px;margin:14px 0}
        h2{font-size:16px;margin:0 0 10px}input,select,textarea{width:100%;box-sizing:border-box;background:#111317;color:#fff;border:1px solid #2e323d;border-radius:10px;padding:10px;margin:6px 0;font-size:14px}
        label.chk{display:inline-flex;align-items:center;gap:6px;margin:6px 14px 10px 0;font-size:13px;color:#d1d5db}label.chk input{width:auto;margin:0}
        button{background:#d85c68;color:#fff;border:none;border-radius:10px;padding:10px 14px;font-weight:600;cursor:pointer;margin-right:8px}
        button.sec{background:#2d313d}pre{font-size:12px;white-space:pre-wrap;color:#a7f3d0}
        </style>
        </head>
        <body>
        <h1>Doki TV 手机助手</h1>
        <p class="sub">在同一局域网下推送搜索词、令牌、弹幕/片源规则或管理备份与诊断日志。</p>
        <section>
          <h2>1. 推送搜索到电视</h2>
          <input id="search" placeholder="输入番剧中文名 / 原名 / 缩写">
          <button onclick="pushSearch()">发送到电视搜索</button>
        </section>
        <section>
          <h2>2. 粘贴服务凭据</h2>
          <input id="bgm" placeholder="Bangumi Access Token（可选）">
          <input id="tmdb" placeholder="TMDB Read Access Token（可选）">
          <input id="dandanId" placeholder="弹弹play AppId（可选）">
          <input id="dandanSec" placeholder="弹弹play AppSecret（可选）">
          <button onclick="pushCreds()">保存到电视钥匙串</button>
        </section>
        <section>
          <h2>3. 配置 AI 助手（免遥控器输 API Key）</h2>
          <select id="aiProvider">
            <option value="deepseek">DeepSeek</option>
            <option value="openai">OpenAI</option>
            <option value="anthropic">Claude (Anthropic)</option>
            <option value="gemini">Google Gemini</option>
            <option value="qwen">通义千问 (Qwen)</option>
            <option value="zhipu">智谱清言 (GLM)</option>
            <option value="doubao">豆包 (火山方舟)</option>
            <option value="kimi">Kimi (Moonshot)</option>
            <option value="grok">Grok (xAI)</option>
            <option value="openrouter">OpenRouter</option>
            <option value="siliconflow">SiliconFlow</option>
            <option value="ollama">本地 Ollama</option>
            <option value="customOpenAI">自定义 OpenAI 兼容</option>
          </select>
          <input id="aiKey" type="password" placeholder="粘贴 API Key（保存到电视钥匙串）">
          <input id="aiBaseURL" placeholder="自定义接口地址（可选，留空用默认）">
          <input id="aiModel" placeholder="指定模型 ID（可选，留空用默认）">
          <div>
            <label class="chk"><input type="checkbox" id="aiSearch" checked>AI 聚合搜索</label>
            <label class="chk"><input type="checkbox" id="aiTranslate" checked>自动翻译日文资料</label>
            <label class="chk"><input type="checkbox" id="aiWatchAlong">播放器微吐槽</label>
          </div>
          <button onclick="pushAI()">推送 AI 配置到电视</button>
          <button class="sec" onclick="testAI()">测试电视端连通性</button>
          <input id="aiAsk" placeholder="用手机直接向电视端 AI 导览提问（如：这集声优是谁？）" style="margin-top:10px">
          <button class="sec" onclick="askAI()">发送提问到电视</button>
          <pre id="aiAnswer" style="margin-top:10px;background:#111317;padding:10px;border-radius:10px;border:1px solid #2e323d;color:#f3f4f6;display:none"></pre>
        </section>
        <section>
          <h2>4. 导入片源 JSON / 弹幕正则 JSON</h2>
          <textarea id="rulesJson" rows="4" placeholder="粘贴片源规则 JSON 或弹幕正则 JSON"></textarea>
          <button onclick="importRules()">导入片源规则</button>
          <button class="sec" onclick="importRegex()">导入弹幕正则</button>
        </section>
        <section>
          <h2>5. 完整备份与诊断日志</h2>
          <a href="/api/backup?t=\(token)" download="doki-backup.json"><button type="button">下载完整备份 JSON</button></a>
          <a href="/api/diagnostics?t=\(token)" download="doki-diagnostics.txt"><button type="button" class="sec">下载诊断日志</button></a>
          <textarea id="backupJson" rows="4" placeholder="粘贴备份 JSON 后点恢复"></textarea>
          <button onclick="restoreBackup()">从 JSON 恢复备份</button>
        </section>
        <pre id="msg"></pre>
        <script>
        const T='\(token)';
        async function post(p,b){const r=await fetch(p+'?t='+T,{method:'POST',headers:{'Content-Type':'application/json','X-Doki-Token':T},body:typeof b==='string'?b:JSON.stringify(b)});const j=await r.json();document.getElementById('msg').textContent=JSON.stringify(j);}
        function pushSearch(){post('/api/search',{query:document.getElementById('search').value});}
        function pushCreds(){post('/api/credentials',{bangumiToken:bgm.value,tmdbToken:tmdb.value,danmakuAppId:dandanId.value,danmakuSecret:dandanSec.value});}
        function pushAI(){post('/api/ai-config',{provider:aiProvider.value,apiKey:aiKey.value,baseURL:aiBaseURL.value,modelID:aiModel.value,aiSearchEnabled:aiSearch.checked,autoTranslate:aiTranslate.checked,watchAlong:aiWatchAlong.checked});}
        function testAI(){post('/api/ai-test',{});}
        let aiPollTimer=null;
        async function pollAILatest(targetId){
          try{
            const r=await fetch('/api/ai-latest?t='+T,{headers:{'X-Doki-Token':T}});
            const j=await r.json();
            const box=document.getElementById('aiAnswer');
            box.style.display='block';
            if(j.status==='failed'){
              box.textContent='请求失败：'+(j.error||'未知错误');
              clearInterval(aiPollTimer);aiPollTimer=null;
              return;
            }
            const header=(j.persona||'看板娘')+(j.status==='streaming'?(j.toolStatus?' · '+j.toolStatus:' · 生成中…'):'');
            box.textContent=header+'\\n\\n'+(j.answer||'正在思考中…');
            if(j.status!=='streaming' && (!targetId || j.messageId===targetId)){
              clearInterval(aiPollTimer);aiPollTimer=null;
            }
          }catch(e){
            clearInterval(aiPollTimer);aiPollTimer=null;
          }
        }
        async function askAI(){
          const q=document.getElementById('aiAsk').value;
          const r=await fetch('/api/ai-ask?t='+T,{method:'POST',headers:{'Content-Type':'application/json','X-Doki-Token':T},body:JSON.stringify({question:q})});
          const j=await r.json();
          document.getElementById('msg').textContent=JSON.stringify(j);
          if(j.ok){
            if(aiPollTimer) clearInterval(aiPollTimer);
            pollAILatest(j.messageId);
            aiPollTimer=setInterval(()=>pollAILatest(j.messageId),700);
          }
        }
        function importRules(){post('/api/rules/import',{json:rulesJson.value});}
        function importRegex(){post('/api/regex/import',{json:rulesJson.value});}
        function restoreBackup(){post('/api/backup',backupJson.value);}
        </script>
        </body></html>
        """
    }
}
