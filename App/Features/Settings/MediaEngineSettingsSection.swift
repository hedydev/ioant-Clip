#if os(macOS)
import SwiftUI
import AppKit

struct MediaEngineSettingsSection: View {
    @EnvironmentObject private var language: LanguagePreferences
    @AppStorage(LocalMediaEngine.enabledKey) private var enabled = true
    @State private var version: String?
    @State private var status = "mediaEngine.checking"
    @State private var checking = false

    var body: some View {
        ModalSection(title: "mediaEngine.title") {
            HStack {
                Label("Media Engine", systemImage: "film").font(.headline)
                Spacer()
                Text(verbatim: language.localized(status)).font(.caption).foregroundStyle(.secondary)
            }
            ModalDescription(key: "mediaEngine.description")
            if let version {
                Text(verbatim: "v" + version).font(.caption).foregroundStyle(.secondary)
                Toggle(isOn: $enabled) {
                    Text(verbatim: language.localized("mediaEngine.enabled"))
                }
                Button {
                    NSWorkspace.shared.open(LocalMediaEngine.root)
                } label: { Text(verbatim: language.localized("mediaEngine.openFolder")) }
                    .buttonStyle(.bordered)
            }
            Button {
                Task { await check() }
            } label: {
                if checking { ProgressView().controlSize(.small) }
                else { Label { Text(verbatim: language.localized("mediaEngine.check")) } icon: { Image(systemName: "arrow.clockwise") } }
            }.buttonStyle(.bordered).disabled(checking)
            if version == nil { ModalDescription(key: "mediaEngine.installHint") }
        }
        .task { await presence() }
    }

    private func presence() async {
        do {
            version = try await LocalMediaEngine.shared.installedVersion()
            status = "mediaEngine.installed"
        } catch {
            version = nil
            status = (error as? MediaEngineError)?.key ?? "mediaEngine.failed"
        }
    }
    private func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        await presence()
        guard version != nil else { return }
        do {
            let capabilities = try await LocalMediaEngine.shared.capabilities()
            status = capabilities.prepareAvailable == true ? "mediaEngine.available" : "mediaEngine.analysisOnly"
        } catch { status = (error as? MediaEngineError)?.key ?? "mediaEngine.failed" }
    }
}
#endif
