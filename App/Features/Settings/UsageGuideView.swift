import SwiftUI

/// One app-owned offline HTML guide shared with the static website.
struct UsageGuideView: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let code = language.resolvedLanguage()
        #if os(macOS)
        let platform = "mac"
        #else
        let platform = "ios"
        #endif
        let theme = scheme == .dark ? "dark" : "light"
        Group {
            if let resources = Bundle.main.resourceURL,
               let html = UsageGuideDocument.load(resources: resources, language: code, platform: platform, theme: theme) {
                // Explicit preference and resource identity, not sheet locale.
                // Recreate WebKit when the selected language changes.
                ReaderHTMLPreview(html: html)
                    .id(code)
            } else {
                ContentUnavailableView {
                    Label { Text(verbatim: language.localized("reader.preview.error")) } icon: { Image(systemName: "book.closed") }
                }
            }
        }
        .accessibilityIdentifier("clip-usage-guide-page")
    }
}
