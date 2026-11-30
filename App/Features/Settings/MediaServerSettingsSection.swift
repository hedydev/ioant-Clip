import SwiftUI

struct MediaServerSettingsSection: View {
    @EnvironmentObject private var language: LanguagePreferences
    @AppStorage(MediaServerConfiguration.endpointKey) private var endpoint = ""
    @AppStorage(MediaServerConfiguration.localPreferredKey) private var preferLocal = true
    private var effectiveEndpoint: String { MediaServerConfiguration.effectiveEndpoint(endpoint,preferLocal:preferLocal) }
    @State private var address = ""
    @State private var token = ""
    @State private var checking = false
    @State private var issue: String?
    var body: some View {
        ModalSection(title:"mediaServer.title") {
            ModalDescription(key:"mediaServer.description")
            #if os(macOS)
            Toggle(isOn:$preferLocal) { Text(verbatim:language.localized("mediaServer.preferLocal")) }
            if endpoint.isEmpty && preferLocal {
                ModalDescription(key:MediaServerConfiguration.localAvailable ? "mediaServer.localDetected" : "mediaServer.localMissing")
            }
            #endif
            TextField(language.localized("mediaServer.address"),text:$address)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
            SecureField(language.localized("mediaServer.token"),text:$token)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !effectiveEndpoint.isEmpty {
                Text(verbatim:effectiveEndpoint).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(language.localized("mediaServer.save")) { save() }
                    .disabled(address.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || token.isEmpty || checking)
                Button(language.localized("mediaEngine.check")) { Task { await check() } }
                    .disabled(effectiveEndpoint.isEmpty || checking)
                if !endpoint.isEmpty {
                    Button(language.localized("mediaServer.disconnect"),role:.destructive) { disconnect() }.disabled(checking)
                }
                if checking { ProgressView().controlSize(.small) }
            }.buttonStyle(.bordered)
            if let issue { ModalDescription(key:issue) }
        }
        .onAppear { address = endpoint }
    }
    private func save() {
        do {
            let url = try MediaServerConfiguration.endpoint(address)
            guard url.absoluteString != MediaServerConfiguration.localEndpoint else { throw MediaEngineError.invalid }
            try MediaServerConfiguration.store(token.trimmingCharacters(in:.whitespacesAndNewlines),endpoint:url)
            endpoint = url.absoluteString
            address = endpoint; token = ""
            issue = "mediaServer.saved"
        } catch { issue = (error as? MediaEngineError)?.key ?? "mediaEngine.failed" }
    }
    private func disconnect() {
        do {
            try MediaServerConfiguration.remove(MediaServerConfiguration.endpoint(endpoint))
            endpoint = ""; address = ""; token = ""; issue = nil
        } catch { issue = (error as? MediaEngineError)?.key ?? "mediaEngine.failed" }
    }
    private func check() async {
        checking = true; defer { checking = false }
        do {
            try await MediaServerClient.shared.check(endpoint:effectiveEndpoint)
            issue = "mediaServer.connected"
        } catch { issue = (error as? MediaEngineError)?.key ?? "mediaEngine.networkError" }
    }
}
