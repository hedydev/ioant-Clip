import SwiftUI

/// One app-owned offline HTML guide shared with the static website.
struct UsageGuideView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme

    private var html: String? {
        let language = CaptureLanguage.canonical(locale.identifier) ?? "en"
        let url = Bundle.main.url(forResource: language, withExtension: "html", subdirectory: "guide")
            ?? Bundle.main.url(forResource: "en", withExtension: "html", subdirectory: "guide")
        guard let url, let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        #if os(macOS)
        let platform = "mac"
        #else
        let platform = "ios"
        #endif
        let theme = scheme == .dark ? "dark" : "light"
        return source
            .replacingOccurrences(of: "data-platform=\"all\"", with: "data-platform=\"\(platform)\"")
            .replacingOccurrences(of: "data-theme=\"auto\"", with: "data-theme=\"\(theme)\"")
    }

    var body: some View {
        Group {
            if let html {
                // Existing nonpersistent, script-disabled WebKit preview.
                // Let WebKit own scrolling; do not nest in ModalScrollPage.
                ReaderHTMLPreview(html: html)
            } else {
                ContentUnavailableView("reader.preview.error", systemImage: "book.closed")
            }
        }
        .accessibilityIdentifier("clip-usage-guide-page")
    }
}
