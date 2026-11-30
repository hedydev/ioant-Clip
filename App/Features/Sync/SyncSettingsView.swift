import SwiftUI
import CryptoKit

struct SyncSettingsView: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    @State private var confirmConnect = false
    @State private var showBudget = false
    @State private var accountVerification = "sync.v2.accountChecking"

    private let limits: [Int64] = [536870912,1073741824,2147483648,5368709120,10737418240]

    var body: some View {
        ModalScrollPage {
            LocalStorageSection()
            ModalSection(title: "sync.icloud") {
                if !store.cloudAvailable {
                    Text(verbatim: language.localized("sync.disconnected")).foregroundStyle(.secondary)
                    ModalDescription(key:"sync.v2.pending")
                } else if store.activeCloudAccount == nil {
                    Text(verbatim: language.localized("sync.disconnected")).foregroundStyle(.secondary)
                    ModalDescription(key:"sync.v2.localFirst")
                    Button(language.localized("sync.connect")) { confirmConnect = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.cloudBusy)
                        .accessibilityIdentifier("clip-v2-cloud-connect")
                } else {
                    Label { Text(verbatim: language.localized("sync.bound")) } icon: { Image(systemName:"icloud") }
                    if let account = store.activeCloudAccount {
                        LabeledContent {
                            Text(verbatim: accountDisplayCode(account)).monospacedDigit().textSelection(.enabled)
                        } label: { Text(verbatim: language.localized("sync.v2.accountCode")) }
                        Text(verbatim: language.localized(accountVerification)).font(.caption).foregroundStyle(.secondary)
                        ModalDescription(key:"sync.v2.accountPrivacy")
                    }
                    ModalDescription(key:"sync.v2.localFirst")
                    HStack {
                        Button(language.localized("sync.pause")) { store.pauseV2Cloud() }
                        Button(language.localized("sync.v2.refreshUsage")) { Task { await store.refreshV2CloudUsage() } }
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
                        } label: { Text(verbatim: language.localized("sync.v2.cloudClips")) }
                        LabeledContent {
                            if let bytes = usage.logicalBudgetBytes {
                                Text(bytes,format:.byteCount(style:.binary)).monospacedDigit()
                            } else {
                                Text(verbatim: language.localized("sync.v2.noLimit"))
                            }
                        } label: { Text(verbatim: language.localized("sync.v2.budget")) }
                        Button(language.localized("sync.v2.changeBudget")) { showBudget = true }
                            .disabled(store.cloudBusy)
                            .accessibilityIdentifier("clip-v2-cloud-budget")
                        ModalDescription(key:"sync.v2.estimateNotice")
                    }
                }
                if let activity = store.cloudActivity {
                    CloudActivityLabel(activity:activity)
                } else if store.cloudBusy {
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
        .task(id: store.activeCloudAccount) {
            accountVerification = "sync.v2.accountChecking"
            guard let account = store.activeCloudAccount else { return }
            let result = await store.verifyV2CloudAccount(account)
            guard !Task.isCancelled, store.activeCloudAccount == account else { return }
            accountVerification = result
        }
        .confirmationDialog(Text(verbatim: language.localized("sync.consent.title")),isPresented:$confirmConnect,titleVisibility:.visible) {
            Button(language.localized("sync.connect")) { Task { await store.connectV2Cloud() } }
            Button(language.localized("common.cancel"),role:.cancel) {}
        } message: { Text(verbatim: language.localized("sync.v2.connectConsent")) }
        .confirmationDialog(Text(verbatim: language.localized("sync.v2.changeBudget")),isPresented:$showBudget,titleVisibility:.visible) {
            ForEach(limits,id:\.self) { bytes in
                Button { Task { await store.changeV2CloudBudget(bytes) } } label: {
                    Text(bytes,format:.byteCount(style:.binary))
                }
            }
            Button(language.localized("sync.v2.noLimit")) { Task { await store.changeV2CloudBudget(nil) } }
            Button(language.localized("common.cancel"),role:.cancel) {}
        } message: { Text(verbatim: language.localized("sync.v2.budgetConsent")) }
    }

    private func accountDisplayCode(_ account: SyncAccount) -> String {
        // Short local comparison code, not a login identifier or Apple email.
        SHA256.hash(data: Data(account.accountID.utf8)).prefix(5)
            .map { String(format: "%02X", Int($0)) }.joined()
    }

    private func usageRow(_ key: String, bytes: Int64) -> some View {
        LabeledContent {
            Text(bytes,format:.byteCount(style:.file)).monospacedDigit()
        } label: { Text(verbatim:language.localized(key)) }
    }
}
