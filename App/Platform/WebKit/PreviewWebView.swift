import Foundation
import WebKit

final class PreviewCoordinator: NSObject, WKNavigationDelegate {
    private var loadedHTML: String?
    private var pendingNavigation: WKNavigation?
    var onLoad: ((Bool) -> Void)?
    var onLink: ((URL) -> Void)?
    var onSize: ((CGFloat) -> Void)?

    func render(_ html: String, in view: WKWebView, force: Bool = false) {
        guard force || loadedHTML != html else { return }
        loadedHTML = html
        pendingNavigation = view.loadHTMLString(html, baseURL: nil)
        if pendingNavigation == nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadedHTML == html, self.pendingNavigation == nil else { return }
                self.onLoad?(false)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(navigation, succeeded: true)
        measure(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, succeeded: false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, succeeded: false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pendingNavigation = nil
        onLoad?(false)
    }

    // Evaluate only a fixed, app-owned geometry query in an isolated world;
    // archived page scripts remain disabled.
    func measure(_ view: WKWebView) {
        guard onSize != nil, pendingNavigation == nil else { return }
        let expected = loadedHTML
        view.evaluateJavaScript("Math.max(document.body?.scrollHeight || 0, (document.body?.getBoundingClientRect().bottom || 0) + 16)", in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.loadedHTML == expected, case .success(let value) = result,
                  let number = value as? NSNumber, number.doubleValue.isFinite else { return }
            self.onSize?(CGFloat(max(80, min(100000, number.doubleValue))))
        }
    }

    private func finish(_ navigation: WKNavigation?, succeeded: Bool) {
        guard let navigation, navigation === pendingNavigation else { return }
        pendingNavigation = nil
        onLoad?(succeeded)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        if action.navigationType == .linkActivated {
            decisionHandler(.cancel)
            if let url = action.request.url, ["http", "https"].contains(scheme),
               url.host != nil, url.user == nil, url.password == nil {
                onLink?(url)
            }
            return
        }
        decisionHandler(["about", "data"].contains(scheme) ? .allow : .cancel)
    }
}
func previewWebView(_ coordinator: PreviewCoordinator) -> WKWebView {
    let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); config.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: .zero, configuration: config); view.navigationDelegate = coordinator; return view
}
