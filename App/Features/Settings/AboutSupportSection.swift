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
            VStack(alignment: .leading, spacing: 0) {
                legalLink("settings.about.privacy", icon: "hand.raised", destination: site + "privacy.html")
                legalLink("settings.about.terms", icon: "doc.text", destination: site + "terms.html")
                NavigationLink {
                    UsageGuideView()
                        .navigationTitle(Text(verbatim: language.localized("settings.guide.title")))
                } label: {
                    AboutSupportRow(title: language.localized("settings.guide.title"), icon: "lightbulb", indicator: "chevron.right")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("clip-support-guide")
                legalLink("settings.about.website", icon: "globe", destination: site)
                legalLink("settings.about.contact", icon: "envelope", destination: "mailto:hedydev@gmail.com")
                Text(verbatim: "hedydev@gmail.com")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.leading, AboutSupportRow.iconWidth + LayoutMetrics.small)
                    .padding(.top, LayoutMetrics.xSmall)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func legalLink(_ key: String, icon: String, destination: String) -> some View {
        Link(destination: URL(string: destination)!) {
            AboutSupportRow(title: language.localized(key), icon: icon, indicator: "arrow.up.right")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(key)
    }
}

/// Identical visual layout for internal navigation and external links.
/// Use the selected app theme, not the platform's default link/button styling.
private struct AboutSupportRow: View {
    @Environment(\.clipTheme) private var theme
    static let iconWidth: CGFloat = 20
    let title: String
    let icon: String
    let indicator: String

    var body: some View {
        HStack(spacing: LayoutMetrics.small) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .regular))
                .frame(width: Self.iconWidth, alignment: .center)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: indicator)
                .font(.caption)
                .frame(width: 16, alignment: .trailing)
                .foregroundStyle(theme.secondaryText)
                .accessibilityHidden(true)
        }
        .foregroundStyle(theme.action)
        .padding(.vertical, LayoutMetrics.xSmall)
        .frame(minHeight: ClipControlMetrics.actionTarget)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
