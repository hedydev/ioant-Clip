import SwiftUI

/// Always available, including Free, offline and unconfigured purchase builds.
/// Legal links use the live localized website as the single source of truth.
struct AboutSupportSection: View {
    @EnvironmentObject private var language: LanguagePreferences
    private var site: String {
        let code = language.resolvedLanguage()
        return "https://clip.ioant.com/" + (["zh-Hans", "zh-Hant", "ja", "ko"].contains(code) ? code + "/" : "")
    }
    var body: some View {
        ModalSection(title: "settings.about.title") {
            legalLink("settings.about.privacy", icon: "hand.raised", destination: site + "privacy.html")
            legalLink("settings.about.terms", icon: "doc.text", destination: site + "terms.html")
            NavigationLink {
                UsageGuideView()
                    .navigationTitle(Text(verbatim: language.localized("settings.guide.title")))
            } label: {
                Label { Text(verbatim: language.localized("settings.guide.title")) } icon: { Image(systemName: "book") }
            }
            legalLink("settings.about.website", icon: "globe", destination: site)
            legalLink("settings.about.contact", icon: "envelope", destination: "mailto:hedydev@gmail.com")
            Text(verbatim: "hedydev@gmail.com")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
    private func legalLink(_ key: String, icon: String, destination: String) -> some View {
        Link(destination: URL(string: destination)!) {
            HStack {
                Label { Text(verbatim: language.localized(key)) } icon: { Image(systemName: icon) }
                Spacer()
                Image(systemName: "arrow.up.right").font(.caption)
            }
        }
        .accessibilityIdentifier(key)
    }
}
