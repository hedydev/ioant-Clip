import SwiftUI
import WebKit

#if os(macOS)
struct HTMLPreview: NSViewRepresentable {
    let html: String
    var onLoad: ((Bool) -> Void)? = nil
    var onLink: ((URL) -> Void)? = nil
    var onSize: ((CGFloat) -> Void)? = nil
    var forwardVerticalWheel = false
    var onScroll: ((CGFloat) -> Void)? = nil
    var onFirstDisplay: (() -> Void)? = nil
    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }
    func makeNSView(context: Context) -> WKWebView { previewWebView(context.coordinator, reuseWarmReader: true) }
    func updateNSView(_ view: WKWebView, context: Context) {
        (view as? LayoutAwarePreviewWebView)?.forwardVerticalWheel = forwardVerticalWheel
        context.coordinator.onLoad = onLoad
        context.coordinator.onFirstDisplay = onFirstDisplay
        context.coordinator.onLink = onLink
        context.coordinator.onSize = onSize
        context.coordinator.render(html, in: view)
    }
}
#else
struct HTMLPreview: UIViewRepresentable {
    let html: String
    var onLoad: ((Bool) -> Void)? = nil
    var onLink: ((URL) -> Void)? = nil
    var onSize: ((CGFloat) -> Void)? = nil
    var forwardVerticalWheel = false
    var onScroll: ((CGFloat) -> Void)? = nil
    var onFirstDisplay: (() -> Void)? = nil
    func makeCoordinator() -> PreviewCoordinator { PreviewCoordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let view = previewWebView(context.coordinator, reuseWarmReader: true)
        context.coordinator.observeReaderScroll(view)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onReaderScroll = onScroll
        context.coordinator.onLoad = onLoad
        context.coordinator.onFirstDisplay = onFirstDisplay
        context.coordinator.onLink = onLink
        context.coordinator.onSize = onSize
        context.coordinator.render(html, in: view)
    }
}
#endif

struct ReaderHTMLPreview: View {
    let html: String
    @Environment(\.readerScrollHandler) private var readerScroll
    @State private var pendingLink: URL?
    var onSize: ((CGFloat) -> Void)? = nil
    var forwardVerticalWheel = false
    var onReady: (() -> Void)? = nil
    @State private var loadedHTML: String?
    @State private var succeeded = false

    private func markFirstDisplay() {
        loadedHTML = html
        succeeded = true
        onReady?()
    }

    var body: some View {
        let finished = loadedHTML == html
        HTMLPreview(html: html, onLoad: { success in
            // Sized merged blocks and exports still wait for full completion.
            // A standalone reader has a separate first-display callback.
            if success && onSize == nil { return }
            loadedHTML = html
            succeeded = success
            if success { onReady?() }
        }, onLink: { pendingLink = $0 }, onSize: onSize, forwardVerticalWheel: forwardVerticalWheel, onScroll: readerScroll,
           onFirstDisplay: onSize == nil ? { markFirstDisplay() } : nil)
        .opacity(finished && succeeded ? 1 : 0)
        .accessibilityHidden(!finished || !succeeded)
        .clipLinkConfirmation($pendingLink)
        .overlay {
            if !finished {
                ReaderLoadingView()
            } else if !succeeded {
                ContentUnavailableView("reader.preview.error", systemImage: "doc.badge.exclamationmark")
            }
        }
    }
}

private struct ClipLinkConfirmation: ViewModifier {
    @Environment(\.openURL) private var openURL
    @Binding var link: URL?
    func body(content: Content) -> some View {
        content.alert("reader.links.confirm", isPresented: Binding(get: { link != nil }, set: { if !$0 { link = nil } }), presenting: link) { url in
            Button("reader.links.open") { openURL(url) }
            Button("common.cancel", role: .cancel) { }
        } message: { url in Text(verbatim: url.absoluteString) }
    }
}

extension View {
    func clipLinkConfirmation(_ link: Binding<URL?>) -> some View {
        modifier(ClipLinkConfirmation(link: link))
    }
}
