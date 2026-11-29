import SwiftUI

struct SyncSettingsView: View {
    var body: some View {
        ModalScrollPage {
            LocalStorageSection()
            ModalSection(title: "sync.icloud") {
                Text("sync.disconnected").foregroundStyle(.secondary)
                ModalDescription(key: "sync.v2.pending")
            }
        }
    }
}
