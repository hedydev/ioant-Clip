import SwiftUI

/// One app-owned offline HTML guide shared with the static website.
struct UsageGuideView: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.clipTheme) private var clipTheme
    @AppStorage("ioant.clip.guide.viewed.v1") private var guideViewed = false

    private func viewed() {
        #if DEBUG && os(iOS) && targetEnvironment(simulator)
        if GuidePresentationProbe.enabled {
            GuidePresentationProbe.appeared()
            return
        }
        #endif
        guideViewed = true
    }

    var body: some View {
        #if os(iOS)
        // The native view is generated from the exact same bundled HTML
        // source. No WebKit process launch, network or blank loading screen.
        UsageGuideNativePage(code: language.resolvedLanguage(), onViewed: viewed)
            .background(clipTheme.readerSurface.ignoresSafeArea())
            .toolbarBackground(clipTheme.readerSurface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(scheme, for: .navigationBar)
            .accessibilityIdentifier("clip-usage-guide-page")
        #else
        let code = language.resolvedLanguage()
        #if os(macOS)
        let platform = "mac"
        #else
        let platform = "ios"
        #endif
        let dark = scheme == .dark
        let theme = dark ? "dark" : "light"
        let palette = clipTheme.accent.palette.resolved(dark: dark)
        let colors = [
            "bg": palette.reader.cssHex,
            "card": palette.panel.cssHex,
            "text": ThemeRGB(dark ? 0xF3F3F4 : 0x212126).cssHex,
            "sub": ThemeRGB(dark ? 0xC3C3CA : 0x5B5B65).cssHex,
            "line": palette.divider.cssHex,
            "accent": palette.action.cssHex,
            "step": palette.filter.cssHex,
            "number": palette.panel.cssHex
        ]
        Group {
            if let resources = Bundle.main.resourceURL,
               let html = UsageGuideDocument.load(resources: resources, language: code, platform: platform, theme: theme, colors: colors) {
                // Explicit preference and resource identity, not sheet locale.
                // Recreate WebKit when the selected language changes.
                ReaderHTMLPreview(html: html, onReady: viewed)
                    .id(code + ":" + clipTheme.accent.rawValue + ":" + theme)
            } else {
                ContentUnavailableView {
                    Label { Text(verbatim: language.localized("reader.preview.error")) } icon: { Image(systemName: "book.closed") }
                }
            }
        }
        .background(clipTheme.readerSurface)
        .accessibilityIdentifier("clip-usage-guide-page")
        #endif
    }
}
