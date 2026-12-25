#if os(iOS) || os(macOS)
import Foundation
import WebKit
#if os(iOS)
import UIKit
#endif
import DokiCore
import DokiPlayback

@MainActor
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: (any WKScriptMessageHandler)?

    init(target: any WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Headless WKWebView media sniffer for sites requiring browser execution,
/// ad-rule blocking, JS XHR/fetch/video interception, header/cookie capture,
/// and optional LAN `MediaProxyServer` relay for Apple TV casting.
@MainActor
final class WebKitSourceSniffer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    struct Hit: Sendable, Equatable, Identifiable {
        var id: String { url.absoluteString }
        let url: URL
        let mimeType: String?
        let headers: [String: String]
        let mediaTypeHint: String?

        init(
            url: URL,
            mimeType: String?,
            headers: [String: String] = [:],
            mediaTypeHint: String? = nil
        ) {
            self.url = url
            self.mimeType = mimeType
            self.headers = headers
            self.mediaTypeHint = mediaTypeHint
        }
    }

    private static let handlerName = "dokiMediaHook"
    private static let ruleListID = "doki-adblock-rules-v1"
    private static let defaultUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let adBlockJSON = """
    [
      {"trigger":{"url-filter":".*(googlesyndication|doubleclick|adservice|popads|taboola|outbrain).*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":".*(/ads/|/ad/|guanggao).*","resource-type":["media","script"]},"action":{"type":"block"}}
    ]
    """

    private static let hookScriptSource = """
    (() => {
      if (window.__dokiHookInstalled) return;
      window.__dokiHookInstalled = true;
      const report = (url, mime) => {
        if (!url || typeof url !== 'string') return;
        try {
          window.webkit.messageHandlers.dokiMediaHook.postMessage({
            url: new URL(url, location.href).href,
            mime: mime || '',
            referer: location.href,
            ua: navigator.userAgent
          });
        } catch (e) {}
      };
      const origFetch = window.fetch;
      window.fetch = function(input, init) {
        try {
          const u = typeof input === 'string' ? input : (input && input.url);
          if (u) report(u, '');
        } catch (e) {}
        return origFetch.apply(this, arguments);
      };
      const origOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(method, url) {
        try { if (url) report(String(url), ''); } catch (e) {}
        return origOpen.apply(this, arguments);
      };
      const scanMedia = () => {
        document.querySelectorAll('video, source').forEach(el => {
          const src = el.currentSrc || el.src;
          if (src) report(src, el.type || '');
        });
        try {
          performance.getEntriesByType('resource').forEach(entry => {
            if (entry && entry.name) report(entry.name, '');
          });
        } catch (e) {}
      };
      document.addEventListener('loadedmetadata', scanMedia, true);
      setInterval(scanMedia, 1000);
    })();
    """

    private(set) var hits: [Hit] = []
    private var continuation: CheckedContinuation<Hit?, Never>?
    private var activeSniffID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var contentRulesTask: Task<Void, Never>?
    private var currentReferer: String?
    private var rulesPrepared = false
    private var didCreateWebView = false
    private var didCreateContentController = false

    private lazy var contentController: WKUserContentController = {
        didCreateContentController = true
        let controller = WKUserContentController()
        let script = WKUserScript(
            source: Self.hookScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        controller.addUserScript(script)
        controller.add(WeakScriptMessageHandler(target: self), name: Self.handlerName)
        return controller
    }()

    private lazy var webView: WKWebView = {
        didCreateWebView = true
        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 220), configuration: config)
        view.customUserAgent = Self.defaultUserAgent
        view.isInspectable = false
        view.navigationDelegate = self
        #if os(iOS)
        view.isOpaque = false
        view.backgroundColor = .clear
        #endif
        return view
    }()

    deinit {
        timeoutTask?.cancel()
        contentRulesTask?.cancel()
        continuation?.resume(returning: nil)
        continuation = nil
    }

    func invalidate() {
        cancelActiveSniff(returning: nil)
        contentRulesTask?.cancel()
        contentRulesTask = nil
        if didCreateContentController {
            contentController.removeScriptMessageHandler(forName: Self.handlerName)
        }
        if didCreateWebView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.loadHTMLString("", baseURL: nil)
            #if os(iOS)
            webView.removeFromSuperview()
            #endif
        }
    }

    func sniff(pageURL: URL, timeoutSeconds: TimeInterval = 12) async -> Hit? {
        cancelActiveSniff(returning: nil)
        hits.removeAll()
        currentReferer = pageURL.absoluteString
        let sniffID = UUID()
        activeSniffID = sniffID

        await prepareContentRules()
        guard !Task.isCancelled, activeSniffID == sniffID else { return nil }

        #if os(iOS)
        if webView.superview == nil,
           let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let hostView = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first {
            webView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
            webView.alpha = 0.01
            webView.isUserInteractionEnabled = false
            hostView.addSubview(webView)
        }
        #endif

        var req = URLRequest(url: pageURL, timeoutInterval: timeoutSeconds)
        req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        webView.customUserAgent = Self.defaultUserAgent
        webView.load(req)

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard activeSniffID == sniffID, !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }
                self.continuation = continuation
                self.timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard let self, self.activeSniffID == sniffID else { return }
                    self.finishSniff(id: sniffID, hit: self.preferredHit())
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.activeSniffID == sniffID else { return }
                self.cancelActiveSniff(returning: nil)
            }
        }
    }

    private func preferredHit() -> Hit? {
        hits.first { $0.mediaTypeHint == "m3u8" }
            ?? hits.first { $0.mediaTypeHint == "mp4" }
            ?? hits.first
    }

    private func cancelActiveSniff(returning result: Hit?) {
        activeSniffID = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = continuation {
            continuation = nil
            pending.resume(returning: result)
        }
        if didCreateWebView {
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil)
            #if os(iOS)
            webView.removeFromSuperview()
            #endif
        }
    }

    private func finishSniff(id: UUID, hit: Hit?) {
        guard activeSniffID == id else { return }
        cancelActiveSniff(returning: hit)
    }

    private func prepareContentRules() async {
        guard !rulesPrepared else { return }
        if let existing = contentRulesTask {
            await existing.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self, let store = WKContentRuleListStore.default() else { return }
            let list: WKContentRuleList? = await withCheckedContinuation { continuation in
                store.compileContentRuleList(forIdentifier: Self.ruleListID, encodedContentRuleList: Self.adBlockJSON) { compiled, _ in
                    continuation.resume(returning: compiled)
                }
            }
            if let list {
                self.contentController.add(list)
                self.rulesPrepared = true
            }
            self.contentRulesTask = nil
        }
        contentRulesTask = task
        await task.value
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let url = navigationResponse.response.url,
           Self.looksLikeMedia(url: url, mime: navigationResponse.response.mimeType) {
            recordCandidate(url: url, mime: navigationResponse.response.mimeType, ua: nil)
        }
        decisionHandler(.allow)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName,
              let dict = message.body as? [String: Any],
              let urlStr = dict["url"] as? String,
              let url = URL(string: urlStr),
              Self.looksLikeMedia(url: url, mime: dict["mime"] as? String) else {
            return
        }
        recordCandidate(
            url: url,
            mime: dict["mime"] as? String,
            ua: dict["ua"] as? String,
            referer: dict["referer"] as? String
        )
    }

    private func recordCandidate(url: URL, mime: String?, ua: String?, referer: String? = nil) {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let capturedReferer = referer ?? currentReferer
        let sniffID = activeSniffID
        guard !hits.contains(where: { $0.url == url }) else { return }

        store.getAllCookies { [weak self] cookies in
            Task { @MainActor [weak self] in
                guard let self, self.activeSniffID == sniffID else { return }
                var headers: [String: String] = [:]
                if let capturedReferer { headers["Referer"] = capturedReferer }
                if let ua, !ua.isEmpty { headers["User-Agent"] = ua }
                let host = url.host?.lowercased() ?? ""
                let path = url.path.isEmpty ? "/" : url.path
                let isHTTPS = url.scheme?.lowercased() == "https"
                let now = Date()
                let matchingCookies = cookies.filter { cookie in
                    if cookie.isSecure, !isHTTPS { return false }
                    if let expires = cookie.expiresDate, expires <= now { return false }
                    let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
                    let pathMatch = path == cookiePath || path.hasPrefix(cookiePath.hasSuffix("/") ? cookiePath : cookiePath + "/")
                    guard pathMatch else { return false }
                    let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                    return host == domain || host.hasSuffix(".\(domain)")
                }
                if !matchingCookies.isEmpty {
                    headers["Cookie"] = matchingCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                }
                let ext = url.pathExtension.lowercased()
                let hint: String? = if ext == "m3u8" || mime?.lowercased().contains("mpegurl") == true {
                    "m3u8"
                } else if ext == "mp4" || mime?.lowercased().contains("mp4") == true {
                    "mp4"
                } else {
                    nil
                }
                let hit = Hit(url: url, mimeType: mime, headers: headers, mediaTypeHint: hint)
                if !self.hits.contains(where: { $0.url == url }) {
                    self.hits.append(hit)
                }
                if hint == "m3u8" || hint == "mp4", let sniffID {
                    self.finishSniff(id: sniffID, hit: hit)
                }
            }
        }
    }

    static func looksLikeMedia(url: URL, mime: String?) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        let full = url.absoluteString.lowercased()
        if full.contains("highlight-video.cdn.bcebos.com") || full.contains("/preview/") {
            return false
        }
        let path = url.path.lowercased()
        if path.contains(".m3u8") || path.contains(".mp4") {
            return true
        }
        if full.contains(".m3u8?") || full.contains(".mp4?") { return true }
        guard let mime = mime?.lowercased() else { return false }
        return mime.contains("mpegurl") || mime == "video/mp4"
    }
}

/// Serialized `Sendable` bridge exposing `WebKitSourceSniffer` to `DokiCore`'s
/// `OnlineSourceClient` on iOS and macOS without sharing mutable WKWebView state.
final class WebKitMediaResolverAdapter: WebKitMediaResolving, @unchecked Sendable {
    private actor Gate {
        private var locked = false
        private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, any Error>)] = []

        func acquire() async throws {
            try Task.checkCancellation()
            if !locked {
                locked = true
                return
            }
            let id = UUID()
            try await withTaskCancellationHandler {
                try await self.waitForTurn(id: id)
            } onCancel: {
                Task { await self.cancelWaiter(id: id) }
            }
        }

        private func waitForTurn(id: UUID) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !locked {
                    locked = true
                    continuation.resume()
                    return
                }
                waiters.append((id, continuation))
            }
        }

        private func cancelWaiter(id: UUID) {
            guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
            let entry = waiters.remove(at: index)
            entry.continuation.resume(throwing: CancellationError())
        }

        func release() {
            if !waiters.isEmpty {
                let next = waiters.removeFirst()
                next.continuation.resume()
            } else {
                locked = false
            }
        }
    }

    private let gate = Gate()

    func resolve(pageURL: URL, timeoutSeconds: TimeInterval) async -> WebKitSniffedMedia? {
        do {
            try await gate.acquire()
        } catch {
            return nil
        }
        let gate = self.gate
        defer { Task { await gate.release() } }
        guard !Task.isCancelled else { return nil }
        return await performMainActorSniff(pageURL: pageURL, timeoutSeconds: timeoutSeconds)
    }

    @MainActor
    private func performMainActorSniff(pageURL: URL, timeoutSeconds: TimeInterval) async -> WebKitSniffedMedia? {
        let sniffer = WebKitSourceSniffer()
        defer { sniffer.invalidate() }
        guard let hit = await sniffer.sniff(pageURL: pageURL, timeoutSeconds: timeoutSeconds) else {
            return nil
        }
        let mediaType = hit.mediaTypeHint ?? hit.url.pathExtension.lowercased()
        return WebKitSniffedMedia(
            url: hit.url,
            mediaType: mediaType,
            headers: hit.headers,
            userAgent: hit.headers["User-Agent"]
        )
    }
}
#endif
