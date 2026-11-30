import SwiftUI

struct SyncSettingsView: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    @State private var confirmConnect = false
    @State private var showBudget = false

    private let limits: [Int64] = [536870912,1073741824,2147483648,5368709120,10737418240]

    var body: some View {
        ModalScrollPage {
            LocalStorageSection()
            ModalSection(title: "sync.icloud") {
                if !store.cloudAvailable {
                    Text("sync.disconnected").foregroundStyle(.secondary)
                    ModalDescription(key:"sync.v2.pending")
                } else if store.activeCloudAccount == nil {
                    Text("sync.disconnected").foregroundStyle(.secondary)
                    ModalDescription(key:"sync.v2.localFirst")
                    Button("sync.connect") { confirmConnect = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.cloudBusy)
                        .accessibilityIdentifier("clip-v2-cloud-connect")
                } else {
                    Label("sync.bound",systemImage:"icloud")
                    ModalDescription(key:"sync.v2.localFirst")
                    HStack {
                        Button("sync.pause") { store.pauseV2Cloud() }
                        Button("sync.v2.refreshUsage") { Task { await store.refreshV2CloudUsage() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .disabled(store.cloudBusy)
                    if let usage = store.cloudUsage {
                        usageRow("sync.usage.remote",bytes:usage.estimatedUsedBytes)
                        usageRow("sync.v2.referenced",bytes:usage.referencedAssetBytes)
                        usageRow("sync.v2.unreferenced",bytes:usage.retainedUnusedAssetBytes)
                        usageRow("sync.v2.staged",bytes:usage.stagedAssetBytes)
                        usageRow("sync.v2.reserved",bytes:usage.remainingReservedAssetBytes)
                        usageRow("sync.v2.metadata",bytes:usage.currentEntryMetadataBytes)
                        LabeledContent {
                            Text(usage.synchronizedClips,format:.number)
                        } label: { Text("sync.v2.cloudClips") }
                        LabeledContent {
                            if let bytes = usage.logicalBudgetBytes {
                                Text(bytes,format:.byteCount(style:.binary)).monospacedDigit()
                            } else {
                                Text("sync.v2.noLimit")
                            }
                        } label: { Text("sync.v2.budget") }
                        Button("sync.v2.changeBudget") { showBudget = true }
                            .disabled(store.cloudBusy)
                            .accessibilityIdentifier("clip-v2-cloud-budget")
                        ModalDescription(key:"sync.v2.estimateNotice")
                    }
                }
                if store.cloudBusy {
                    ProgressView().controlSize(.small)
                }
                if let issue = store.cloudIssue {
                    ModalDescription(key:issue)
                }
            }
            if store.cloudAvailable, let account = store.activeCloudAccount {
                CloudQueueSection(account:account).id(account)
                CloudCatalogSection(account:account).id(account)
                CloudCleanupSection(account:account).id(account)
            }
        }
        .confirmationDialog(Text("sync.consent.title"),isPresented:$confirmConnect,titleVisibility:.visible) {
            Button("sync.connect") { Task { await store.connectV2Cloud() } }
            Button("common.cancel",role:.cancel) {}
        } message: { Text("sync.v2.connectConsent") }
        .confirmationDialog(Text("sync.v2.changeBudget"),isPresented:$showBudget,titleVisibility:.visible) {
            ForEach(limits,id:\.self) { bytes in
                Button { Task { await store.changeV2CloudBudget(bytes) } } label: {
                    Text(bytes,format:.byteCount(style:.binary))
                }
            }
            Button("sync.v2.noLimit") { Task { await store.changeV2CloudBudget(nil) } }
            Button("common.cancel",role:.cancel) {}
        } message: { Text("sync.v2.budgetConsent") }
    }

    private func usageRow(_ key: String, bytes: Int64) -> some View {
        LabeledContent {
            Text(bytes,format:.byteCount(style:.file)).monospacedDigit()
        } label: { Text(verbatim:language.localized(key)) }
    }
}
