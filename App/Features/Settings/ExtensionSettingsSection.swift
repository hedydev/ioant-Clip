import SwiftUI
import SafariServices
#if os(macOS)
import AppKit
#endif

struct ExtensionSettingsSection: View {
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var language: LanguagePreferences
    @StateObject private var model = ExtensionStatusModel()
    #if os(macOS)
    @State private var openingSafari = false
    @State private var safariNotice: String?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.large) {
        ModalSection(title: "settings.extensions") {
            details("Safari", icon: "safari", status: model.safari.label,
                    description: "settings.extensions.safari.description")
            if model.safariIdentifier != nil { evidenceRow(model.safariEvidence) }
            versionRow(model.safariVersion)
            #if os(macOS)
            registrationRows(model.safariRegistrations)
            #endif
            #if os(macOS)
            Button {
                Task { await openSafariPreferences() }
            } label: { Text(verbatim: language.localized("settings.extensions.openSafari")) }
                .buttonStyle(.bordered).disabled(openingSafari)
                .accessibilityIdentifier("clip-open-safari-settings")
            if let safariNotice {
                Text(verbatim:language.localized(safariNotice)).font(.callout)
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            #endif
            Divider()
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
            #endif
            Divider()
            details("Share", icon: "square.and.arrow.up",
                    status: model.shareSummary,
                    description: "settings.extensions.share.description")
            if model.shareEmbedded { evidenceRow(model.shareEvidence) }
            versionRow(model.shareVersion)
            #if os(macOS)
            registrationRows(model.shareRegistrations)
            Button {
                let target: String
                if #available(macOS 15, *) {
                    target = "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.share-services"
                } else {
                    target = "x-apple.systempreferences:com.apple.ExtensionsPreferences?Sharing"
                }
                if let url = URL(string:target), NSWorkspace.shared.open(url) { return }
                if let fallback = URL(string:"x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                    NSWorkspace.shared.open(fallback)
                }
            } label: { Text(verbatim: language.localized("settings.extensions.openShare")) }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("clip-open-share-settings")
            Text(verbatim:language.localized("settings.extensions.shareManualPath")).font(.caption)
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            #endif
            Divider()
            Button {
                Task { await model.refresh() }
            } label: {
                Label { Text(verbatim: language.localized("settings.extensions.refresh")) } icon: { Image(systemName: "arrow.clockwise") }
            }
            .disabled(model.checking)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("clip-extensions-refresh")
        }
        }
        .task { await model.refresh() }
        .onChange(of: phase) { _, next in
            if next == .active { Task { await model.refresh() } }
        }
    }

    #if os(macOS)
    @MainActor private func openSafariPreferences() async {
        guard !openingSafari else { return }
        openingSafari = true
        defer { openingSafari = false }
        safariNotice = "settings.extensions.safariManualPath"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            safariNotice = "settings.extensions.safariNotFound"
            return
        }
        do {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try await NSWorkspace.shared.openApplication(at:url,configuration:configuration)
            guard let identifier = model.safariIdentifier else { return }
            try await SFSafariApplication.showPreferencesForExtension(withIdentifier:identifier)
            safariNotice = nil
        } catch {
            let e = error as NSError
            NSLog("Clip Safari settings failed: %@ (%ld)",e.domain,e.code)
            safariNotice = "settings.extensions.safariManualPath"
        }
    }
    #endif

    @ViewBuilder private func versionRow(_ version: String?) -> some View {
        if let version {
            LabeledContent {
                Text(verbatim:version).monospacedDigit()
            } label: { Text(verbatim:language.localized("settings.extensions.embeddedVersion")) }
                .font(.caption)
        }
    }

    #if os(macOS)
    @ViewBuilder private func registrationRows(_ rows: [MacExtensionRegistration]) -> some View {
        if !rows.isEmpty {
            Text(verbatim:language.localized("settings.extensions.registeredVersions"))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack {
                    Text(verbatim:row.version).monospacedDigit()
                    Text(verbatim:row.identifier).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    Text(verbatim:row.election)
                }.font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    #endif

    private func details(_ name: String, icon: String, status: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label { Text(verbatim: ["Chrome","Safari","Share"].contains(name) ? name : language.localized(name)) } icon: { Image(systemName: icon) }.font(.headline)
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
