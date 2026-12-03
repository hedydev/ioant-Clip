import Foundation
import WebKit

/// One user-initiated, bounded URL reload inside the share extension.
@MainActor final class ShareURLPageLoader: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private var completion: CheckedContinuation<Data, Error>?
    private var timer: Task<Void, Never>?
    private var capturing = false
    private var script = ""
    private static let maxBytes = 8 * 1024 * 1024

    init(viewport: CGSize, prefersDesktop: Bool) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        #if os(iOS)
        config.defaultWebpagePreferences.preferredContentMode = prefersDesktop ? .desktop : .mobile
        #endif
        webView = WKWebView(frame: CGRect(x: 0, y: 0,
            width: min(8192,max(320,viewport.width)), height: min(8192,max(320,viewport.height))), configuration: config)
        super.init()
        webView.navigationDelegate = self
    }

    private func valid(_ url: URL?) -> Bool {
        guard let url else { return false }
        return ["http","https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host != nil && url.user == nil && url.password == nil
    }

    func capture(_ url: URL) async throws -> Data {
        guard valid(url), completion == nil,
              let path = Bundle.main.url(forResource: "ClipPageCapture", withExtension: "js") else {
            throw WebCapture.ImportError.unsupported
        }
        script = try String(contentsOf: path, encoding: .utf8)
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                self?.finish(.failure(URLError(.timedOut)))
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.httpShouldHandleCookies = false
            if webView.load(request) == nil { finish(.failure(URLError(.cannotLoadFromNetwork))) }
        }
    }

    private func finish(_ result: Result<Data, Error>) {
        guard let continuation = completion else { return }
        completion = nil
        timer?.cancel()
        timer = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allow = action.targetFrame != nil && valid(action.request.url)
        decisionHandler(allow ? .allow : .cancel)
        if !allow && action.targetFrame?.isMainFrame == true { finish(.failure(WebCapture.ImportError.unsupported)) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let http = response.response as? HTTPURLResponse
        let allowed = !response.isForMainFrame || (response.canShowMIMEType &&
            valid(response.response.url) && (200...299).contains(http?.statusCode ?? 0) &&
            ["text/html","application/xhtml+xml"].contains(response.response.mimeType?.lowercased() ?? ""))
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed { finish(.failure(WebCapture.ImportError.unsupported)) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard completion != nil, !capturing else { return }
        capturing = true
        // The bundled capture implementation runs in a client world.
        // The source page cannot substitute its capture function.
        let code = script + """
        \nawait new Promise(resolve => setTimeout(resolve, 350));
        const page = await capture('page', {maxImageBytes: 2 * 1024 * 1024, assetTimeoutMs: 2500, saveVideoFiles: false});
        const payload = JSON.stringify(page);
        if (new TextEncoder().encode(payload).length > 8 * 1024 * 1024) throw new Error('error_large');
        return payload;
        """
        webView.callAsyncJavaScript(code, arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.completion != nil else { return }
            do {
                guard let value = try result.get() as? String, value.utf8.count <= Self.maxBytes else {
                    throw WebCapture.ImportError.tooLarge
                }
                let data = try ShareCaptureComposer.webPageEnvelope(["capture":value])
                self.finish(.success(data))
            } catch { self.finish(.failure(error)) }
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(.failure(error)) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(URLError(.cannotLoadFromNetwork))) }
}
