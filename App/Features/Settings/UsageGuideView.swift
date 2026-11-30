import SwiftUI

/// Static, platform-specific onboarding. Opening the guide never requests
/// permissions, registers hosts, opens an external page, or connects iCloud.
struct UsageGuideView: View {
    @EnvironmentObject private var language: LanguagePreferences
    @Environment(\.clipTheme) private var theme

    var body: some View {
        ModalScrollPage {
            VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(theme.action)
                    .accessibilityHidden(true)
                Text(verbatim: language.localized("settings.guide.welcome"))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                ModalDescription(key: "settings.guide.localFirst")
            }
            section("settings.guide.start", icon: "tray.and.arrow.down", description: "settings.guide.startDetail",
                    steps: ["settings.guide.copy", "settings.guide.paste", "settings.guide.saved"])
            #if os(macOS)
            section("settings.guide.macSafari", icon: "safari", description: "settings.guide.macSafariDetail",
                    steps: ["settings.guide.macSafariSettings", "settings.guide.enableSafari", "settings.guide.capture"])
            section("settings.guide.chrome", icon: "globe", description: "settings.guide.chromeDetail",
                    steps: ["settings.guide.chromeExtract", "settings.guide.chromeLoad", "settings.guide.chromeBridge", "settings.guide.capture"])
            section("settings.guide.screen", icon: "camera.viewfinder", description: "settings.guide.screenDetail",
                    steps: ["settings.guide.screenAction", "settings.guide.screenPermission", "settings.guide.screenSave"])
            #else
            section("settings.guide.mobileSafari", icon: "safari", description: "settings.guide.mobileSafariDetail",
                    steps: ["settings.guide.mobileSafariSettings", "settings.guide.enableSafari", "settings.guide.capture"])
            section("settings.guide.mobileShare", icon: "square.and.arrow.up", description: "settings.guide.mobileShareDetail",
                    steps: ["settings.guide.shareAction", "settings.guide.shareChoose", "settings.guide.saved"])
            #endif
            section("settings.guide.cloud", icon: "icloud", description: "settings.guide.cloudDetail",
                    steps: ["settings.guide.cloudConnect", "settings.guide.cloudSelect", "settings.guide.cloudManage"])
            ModalSection(title: "settings.guide.privacy") {
                ModalDescription(key: "settings.guide.privacyDetail")
            }
        }
        .accessibilityIdentifier("clip-usage-guide-page")
    }

    private func section(_ title: String, icon: String, description: String, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.medium) {
            HStack(alignment: .firstTextBaseline, spacing: LayoutMetrics.small) {
                Image(systemName: icon)
                    .foregroundStyle(theme.action)
                    .accessibilityHidden(true)
                Text(verbatim: language.localized(title))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            ModalDescription(key: description)
            VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, key in
                    if index > 0 {
                        Image(systemName: "arrow.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                            .accessibilityHidden(true)
                    }
                    HStack(alignment: .top, spacing: LayoutMetrics.medium) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(theme.action)
                            .frame(minWidth: 25, minHeight: 25)
                            .background(theme.selectedRow, in: Circle())
                            .accessibilityHidden(true)
                        Text(verbatim: language.localized(key))
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(LayoutMetrics.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}
