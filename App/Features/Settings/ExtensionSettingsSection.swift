import SwiftUI
import SafariServices
#if os(macOS)
import AppKit
#endif

struct ExtensionSettingsSection: View {
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var language: LanguagePreferences
    @StateObject private var model = ExtensionStatusModel()

    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.large) {
        ModalSection(title: "settings.extensions") {
            #if os(macOS)
            details("Chrome", icon: "globe", status: model.chromeSummary,
                    description: "settings.extensions.chrome.description")
            if let date = model.chrome.lastContact {
                LabeledContent {
                    Text(date, format: .dateTime.month().day().hour().minute())
                } label: { Text(verbatim: language.localized("settings.extensions.lastContact")) }
                .font(.caption)
            } else {
                Text(verbatim: language.localized("settings.extensions.noContact")).font(.caption).foregroundStyle(.secondary)
            }
            Button {
                if let chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
                   let target = URL(string: "chrome://extensions/") {
                    NSWorkspace.shared.open([target], withApplicationAt: chromeURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
                }
            } label: { Text(verbatim: language.localized("settings.extensions.openChrome")) }.buttonStyle(.bordered)
                .disabled(!model.chromeInstalled)
            #else
            details("Chrome", icon: "globe", status: model.shareEmbedded ? "settings.extensions.shareAvailable" : "settings.extensions.notEmbedded",
                    description: "settings.extensions.mobileChrome.description")
            Divider()
            details("settings.extensions.share", icon: "square.and.arrow.up",
                    status: model.shareEmbedded ? "settings.extensions.shareAvailable" : "settings.extensions.notEmbedded",
                    description: "settings.extensions.share.description")
            if model.shareEmbedded { evidenceRow(model.shareEvidence) }
            #endif
            Divider()
            details("Safari", icon: "safari", status: model.safari.label,
                    description: "settings.extensions.safari.description")
            if model.safariIdentifier != nil { evidenceRow(model.safariEvidence) }
            #if os(macOS)
            if let safariIdentifier = model.safariIdentifier {
                Button {
                    SFSafariApplication.showPreferencesForExtension(withIdentifier: safariIdentifier) { _ in }
                } label: { Text(verbatim: language.localized("settings.extensions.openSafari")) }.buttonStyle(.bordered)
            }
            #endif
            Button {
                Task { await model.refresh() }
            } label: {
                Label { Text(verbatim: language.localized("settings.extensions.refresh")) } icon: { Image(systemName: "arrow.clockwise") }
            }
            .disabled(model.checking)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("clip-extensions-refresh")
        }
        #if os(macOS)
        Divider()
        MediaEngineSettingsSection()
        #endif
        Divider()
        MediaServerSettingsSection()
        }
        .task { await model.refresh() }
        .onChange(of: phase) { _, next in
            if next == .active { Task { await model.refresh() } }
        }
    }

    private func details(_ name: String, icon: String, status: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label { Text(verbatim: name == "Chrome" || name == "Safari" ? name : language.localized(name)) } icon: { Image(systemName: icon) }.font(.headline)
                Spacer(minLength: LayoutMetrics.small)
                Text(verbatim: language.localized(status)).font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: language.localized(description)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func evidenceRow(_ evidence: SharedExtensionEvidence?) -> some View {
        if let evidence {
            LabeledContent {
                Text(Date(timeIntervalSince1970: evidence.unixSeconds), format: .dateTime.month().day().hour().minute())
            } label: {
                Text(verbatim: language.localized(evidence.activity == .queued ? "settings.extensions.lastQueued" : "settings.extensions.lastContact"))
            }.font(.caption)
        } else {
            Text(verbatim: language.localized("settings.extensions.noActivity")).font(.caption).foregroundStyle(.secondary)
        }
    }

}
