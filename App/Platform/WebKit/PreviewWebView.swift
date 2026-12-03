import Foundation
import WebKit
#if os(iOS) && DEBUG
import os
#endif
#if os(macOS)
import AppKit
#endif

final class PreviewCoordinator: NSObject, WKNavigationDelegate {
    private var loadedHTML: String?
    private var pendingNavigation: WKNavigation?
    var onLoad: ((Bool) -> Void)?
    var onLink: ((URL) -> Void)?
    var onSize: ((CGFloat) -> Void)?
    #if os(iOS)
    var onReaderScroll: ((CGFloat) -> Void)?
    private var readerScrollObservation: NSKeyValueObservation?

    func observeReaderScroll(_ view: WKWebView) {
        readerScrollObservation = view.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
            // Ignore viewport-resize and programmatic layout changes. Only
            // the native vertical gesture/deceleration may move the chrome.
            guard scroll.isDragging || scroll.isDecelerating || scroll.isTracking else { return }
            let offset = max(0,scroll.contentOffset.y + scroll.adjustedContentInset.top)
            DispatchQueue.main.async { [weak self] in self?.onReaderScroll?(offset) }
        }
    }
    #endif

    func render(_ html: String, in view: WKWebView, force: Bool = false) {
        guard force || loadedHTML != html else { return }
        loadedHTML = html
        // Invalidate in-flight geometry from the previous document even
        // when navigation starts before the old async measure completes.
        measureGeneration += 1
        measuredWidth = 0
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
        #if os(iOS)
        layoutChanged(webView)
        #else
        measure(webView)
        #endif
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, succeeded: false)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, succeeded: false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pendingNavigation = nil
        loadedHTML = nil
        measureGeneration += 1
        measuredWidth = 0
        onLoad?(false)
    }

    // Only app-owned geometry queries run in the isolated content world.
    // Measure again on width changes, never on height-only layout passes.
    private var measuredWidth: CGFloat = 0
    private var measureGeneration = 0

    func layoutChanged(_ view: WKWebView) {
        #if os(iOS)
        guard pendingNavigation == nil, view.bounds.width > 0,
              abs(view.bounds.width - measuredWidth) > 0.5 else { return }
        measuredWidth = view.bounds.width
        measureGeneration += 1
        let generation = measureGeneration
        let expected = loadedHTML
        Task { @MainActor [weak self, weak view] in
            guard let self, let view, self.loadedHTML == expected,
                  self.measureGeneration == generation else { return }
            do {
                try await PreviewGeometry.fitToViewport(of: view)
            } catch {
                guard self.loadedHTML == expected, self.measureGeneration == generation else { return }
                // A failed first fit must not suppress another layout attempt.
                self.measuredWidth = 0
                return
            }
            guard self.loadedHTML == expected, self.measureGeneration == generation,
                  let size = try? await PreviewGeometry.contentSize(of: view),
                  self.loadedHTML == expected, self.measureGeneration == generation else { return }
            self.onSize?(max(80, size.height))
        }
        #else
        guard onSize != nil, abs(view.bounds.width - measuredWidth) > 0.5 else { return }
        measure(view)
        #endif
    }

    func measure(_ view: WKWebView) {
        guard onSize != nil, pendingNavigation == nil, view.bounds.width > 0 else { return }
        measuredWidth = view.bounds.width
        measureGeneration += 1
        let generation = measureGeneration
        let expected = loadedHTML
        Task { @MainActor [weak self, weak view] in
            guard let self, let view, let size = try? await PreviewGeometry.contentSize(of: view),
                  self.loadedHTML == expected, self.measureGeneration == generation else { return }
            self.onSize?(max(80, size.height))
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
    let view = LayoutAwarePreviewWebView(frame: .zero, configuration: config)
    view.navigationDelegate = coordinator
    view.layoutCoordinator = coordinator
    return view
}

final class LayoutAwarePreviewWebView: WKWebView {
    weak var layoutCoordinator: PreviewCoordinator?
    #if os(macOS)
    // Only fitted blocks inside the merged reader forward vertical wheel
    // events. A standalone preview and oversized block remain native.
    var forwardVerticalWheel = false
    private var wheelMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor); self.wheelMonitor = nil }
        guard window != nil else { return }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.forwardVerticalWheel,
                  let outer = self.outerReaderScrollView(for: event) else { return event }
            outer.scrollWheel(with: event)
            return nil
        }
    }

    deinit {
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
    }

    func outerReaderScrollView(for event: NSEvent) -> NSScrollView? {
        guard forwardVerticalWheel, let window, event.window === window,
              !isHiddenOrHasHiddenAncestor,
              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              let content = window.contentView else { return nil }
        let location = content.convert(event.locationInWindow, from: nil)
        // A hit outside this actual WebView (or obscured by other UI) must
        // never be intercepted. Preserve link clicks and horizontal wheels.
        guard let hit = content.hitTest(location),
              hit === self || hit.isDescendant(of: self) else { return nil }
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? NSScrollView { return scroll }
            ancestor = view.superview
        }
        return nil
    }

    override func layout() {
        super.layout()
        layoutCoordinator?.layoutChanged(self)
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        layoutCoordinator?.layoutChanged(self)
    }
    #endif
}

/// Use the same geometry for fitted reader blocks and export. Scroll width
/// includes captured desktop layouts wider than the current viewport.
@MainActor enum PreviewGeometry {
    /// Retain fixed captured geometry instead of reflowing every absolute
    /// position. Fit to the current content viewport, including rotations.
    /// This is a view-only change in the isolated app-owned content world.
    static func fitToViewport(of view: WKWebView) async throws {
        _ = try await view.callAsyncJavaScript("""
        const body = document.body, root = document.documentElement;
        if (!body || !root) return false;
        body.style.removeProperty('zoom');
        body.style.removeProperty('width');
        const page = body.querySelector('[data-ioant-layout=page]');
        if (page) page.style.removeProperty('zoom');
        // The desktop archive frame adds 50px even to a mobile capture.
        // Remove that cosmetic frame while preserving the captured stage.
        if (page && page.dataset.ioantLayoutVersion === '2' && page.firstElementChild &&
            page.dataset.ioantFrame === '1' && !page.hasAttribute('data-ioant-conversation')) {
            const stage = page.firstElementChild;
            const width = stage.getBoundingClientRect().width;
            if (width > 0) {
                page.style.setProperty('padding','0','important');
                page.style.setProperty('border','0','important');
                page.style.setProperty('border-radius','0','important');
                page.style.setProperty('width',Math.ceil(width)+'px','important');
                body.style.setProperty('margin','0','important');
                body.style.setProperty('padding','0','important');
                // Fixed archives retain their captured geometry. Fit the
                // actual stage in both directions, including a narrow legacy
                // capture opened on iPad. Never use the share sheet's width.
                const naturalWidth = Math.max(1,Math.ceil(width));
                const available = Math.max(1, viewport);
                // Zoom the captured page, not the document body. A fixed
                // width on body can expand the iOS layout viewport and cause
                // WebKit to apply its own second, unwanted shrinking scale.
                body.style.setProperty('width','auto','important');
                page.style.setProperty('margin','0','important');
                page.style.setProperty('zoom',String(available/Math.ceil(naturalWidth)),'important');
                return true;
            }
        }
        const available = Math.max(1, viewport);
        const rect = body.getBoundingClientRect();
        const computed = getComputedStyle(body);
        const margin = (parseFloat(computed.marginLeft)||0) + (parseFloat(computed.marginRight)||0);
        const width = Math.max(body.scrollWidth, rect.width, root.scrollWidth - margin);
        if (width + margin > available + 1) {
            body.style.setProperty('width',Math.ceil(width)+'px','important');
            body.style.setProperty('zoom',String(Math.min(1,available/(Math.ceil(width)+margin))),'important');
        }
        return true;
        """, arguments: ["viewport": Double(view.bounds.width)], in: nil, contentWorld: .defaultClient)
        #if os(iOS)
        // Let the native viewport settle after changing the archived page's
        // zoom. Match the actual visual viewport if WebKit retained a scale
        // from the initial wide-document layout. Do not fight an active pinch.
        for _ in 0..<2 {
            try await Task.sleep(for: .milliseconds(60))
            guard !view.scrollView.isZooming, !view.scrollView.isDragging,
                  !view.scrollView.isDecelerating, !Task.isCancelled else { break }
            let correction = try await view.callAsyncJavaScript("""
            const page = document.body?.querySelector('[data-ioant-layout=page][data-ioant-frame="1"]:not([data-ioant-conversation])');
            const stage = page?.firstElementChild, visible = window.visualViewport;
            if (!stage || !visible || visible.width <= 0) return false;
            const width = stage.getBoundingClientRect().width;
            const zoom = Number.parseFloat(getComputedStyle(page).zoom) || 1;
            if (width <= 0 || Math.abs(width / visible.width - 1) <= 0.015) return false;
            const next = zoom * visible.width / width;
            if (!Number.isFinite(next) || next < 0.04 || next > 8) return false;
            page.style.setProperty('zoom',String(next),'important');
            return true;
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? Bool
            if correction != true { break }
        }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--clip-reader-geometry-probe") {
            let sample = try await view.callAsyncJavaScript("""
            const stage = document.querySelector('[data-ioant-layout=page]')?.firstElementChild;
            const rect = stage?.getBoundingClientRect(), visual = window.visualViewport;
            if (!rect || !visual || visual.width <= 0) return null;
            return [rect.width,visual.width,rect.left-visual.offsetLeft,visual.scale,document.documentElement.clientWidth];
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? [NSNumber]
            if let sample, sample.count == 5 {
                let coverage = sample[0].doubleValue / sample[1].doubleValue
                let left = sample[2].doubleValue
                let width = Double(view.bounds.width)
                let visual = sample[1].doubleValue
                let scale = sample[3].doubleValue
                let layout = sample[4].doubleValue
                Logger(subsystem:"com.ioant.clip.reader.geometry",category:"viewport").notice("CLIP_GEOMETRY coverage=\(coverage,privacy:.public) left=\(left,privacy:.public) native=\(width,privacy:.public) visual=\(visual,privacy:.public) scale=\(scale,privacy:.public) layout=\(layout,privacy:.public)")
            }
        }
        #endif
        #endif
    }

    static func contentSize(of view: WKWebView) async throws -> CGSize {
        let value: Any = try await withCheckedThrowingContinuation { continuation in
            view.evaluateJavaScript("""
            (() => {
              const body = document.body;
              const root = document.documentElement;
              if (!body || !root) return null;
              const rect = body.getBoundingClientRect();
              const computed = getComputedStyle(body);
              const zoom = parseFloat(computed.zoom) || 1;
              const margin = (parseFloat(computed.marginBottom) || 0) * zoom;
              return [Math.max(root.scrollWidth, body.scrollWidth * zoom, rect.right),
                      Math.max(body.scrollHeight * zoom + Math.max(0, rect.top) + margin,
                               rect.bottom + margin)];
            })()
            """, in: nil, in: .defaultClient) { result in continuation.resume(with: result) }
        }
        guard let values = value as? [NSNumber], values.count == 2,
              values.allSatisfy({ $0.doubleValue.isFinite && $0.doubleValue > 0 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return CGSize(width: ceil(values[0].doubleValue), height: ceil(values[1].doubleValue))
    }
}
