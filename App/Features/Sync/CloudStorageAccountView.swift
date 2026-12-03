import SwiftUI

/// Account/budget and maintenance are secondary pages; the overview never
/// exposes comparison codes, resource reservation details or queue identifiers.
struct CloudStorageAccountView: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let account: SyncAccount
    @State private var accountAlias = ""
    @State private var verification = "sync.v2.accountChecking"
    @State private var showBudget = false
    @State private var confirmDisconnect = false
    @Environment(\.dismiss) private var dismiss
    private let limits: [Int64] = [536870912,1073741824,2147483648,5368709120,10737418240]

    var body: some View {
        if store.activeCloudAccount == account {
            ModalSection(title: "sync.overview.cloudSettings") {
                Text(verbatim: language.localized(verification)).font(.callout).foregroundStyle(.secondary)
                if verification == "sync.v2.accountVerified" {
                    TextField(language.localized("sync.v2.accountAlias"), text: $accountAlias)
                        .textFieldStyle(.roundedBorder)
                    Button(language.localized("common.save")) { store.renameCloudAccount(account, alias: accountAlias) }
                        .buttonStyle(.bordered)
                }
                if let usage = store.cloudUsage {
                    LabeledContent {
                        if let bytes = usage.logicalBudgetBytes { Text(bytes, format: .byteCount(style: .binary)).monospacedDigit() }
                        else { Text(verbatim: language.localized("sync.v2.noLimit")) }
                    } label: { Text(verbatim: language.localized("sync.v2.budget")) }
                    Button(language.localized("sync.v2.changeBudget")) { showBudget = true }
                        .disabled(store.cloudBusy || !store.permitsCloudActivation)
                        .accessibilityIdentifier("clip-v2-cloud-budget")
                    ModalDescription(key: "sync.v2.estimateNotice")
                }
                NavigationLink {
                    ModalScrollPage { CloudStorageAdvancedView(account: account) }
                        .navigationTitle(Text(verbatim: language.localized("sync.overview.advanced")))
                } label: { Text(verbatim: language.localized("sync.overview.advanced")) }
                Button(language.localized("sync.overview.disconnect"), role: .destructive) { confirmDisconnect = true }
                    .disabled(store.cloudBusy)
                if let issue = store.cloudIssue { ModalDescription(key: issue) }
            }
            .task(id: account) {
                let result = await store.verifyV2CloudAccount(account)
                guard !Task.isCancelled, store.activeCloudAccount == account else { return }
                verification = result
                accountAlias = store.cloudAccountHistory.entries.first { $0.id == CloudAccountHistory.key(account) }?.alias ?? ""
            }
            .confirmationDialog(Text(verbatim: language.localized("sync.v2.changeBudget")), isPresented: $showBudget, titleVisibility: .visible) {
                ForEach(limits, id: \.self) { bytes in
                    Button { Task { await store.changeV2CloudBudget(bytes) } } label: { Text(bytes, format: .byteCount(style: .binary)) }
                }
                Button(language.localized("sync.v2.noLimit")) { Task { await store.changeV2CloudBudget(nil) } }
                Button(language.localized("common.cancel"), role: .cancel) {}
            } message: { Text(verbatim: language.localized("sync.v2.budgetConsent")) }
            .confirmationDialog(Text(verbatim: language.localized("sync.overview.disconnect")), isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button(language.localized("sync.overview.disconnect"), role: .destructive) {
                    store.pauseV2Cloud()
                    if store.activeCloudAccount == nil { dismiss() }
                }.disabled(store.cloudBusy)
                Button(language.localized("common.cancel"), role: .cancel) {}
            } message: { Text(verbatim: language.localized("sync.overview.disconnectConfirm")) }
        }
    }
}

struct CloudStorageAdvancedView: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let account: SyncAccount?

    var body: some View {
        if let account, account == store.activeCloudAccount {
            ModalSection(title: "sync.usage.details") {
                LabeledContent {
                    Text(verbatim: String(CloudAccountHistory.key(account).prefix(10))).monospacedDigit().textSelection(.enabled)
                } label: { Text(verbatim: language.localized("sync.v2.accountCode")) }
                ModalDescription(key: "sync.v2.accountPrivacy")
                if let usage = store.cloudUsage {
                    usageRow("sync.usage.remote", bytes: usage.estimatedUsedBytes)
                    usageRow("sync.v2.referenced", bytes: usage.referencedAssetBytes)
                    usageRow("sync.v2.unreferenced", bytes: usage.retainedUnusedAssetBytes)
                    usageRow("sync.v2.staged", bytes: usage.stagedAssetBytes)
                    usageRow("sync.v2.reserved", bytes: usage.remainingReservedAssetBytes)
                    usageRow("sync.v2.metadata", bytes: usage.currentEntryMetadataBytes)
                    ModalDescription(key: "sync.v2.estimateNotice")
                }
            }
            CloudCleanupSection(account: account).id(account)
        }
        if !store.cloudAccountHistory.entries.isEmpty {
            ModalSection(title: "sync.v2.accountHistory") {
                ForEach(store.cloudAccountHistory.entries) { entry in
                    VStack(alignment: .leading, spacing: LayoutMetrics.small) {
                        LabeledContent {
                            Text(verbatim: language.localized(store.activeCloudAccount.map(CloudAccountHistory.key) == entry.id ? "sync.v2.accountCurrent" : "sync.v2.accountOffline"))
                                .foregroundStyle(.secondary)
                        } label: { Text(verbatim: entry.alias ?? String(entry.id.prefix(10))) }
                        if let bytes = entry.estimatedBytes, let count = entry.clipCount, let date = entry.measuredAt {
                            usageRow("sync.v2.lastKnownUsage", bytes: bytes)
                            LabeledContent { Text(count, format: .number) } label: { Text(verbatim: language.localized("sync.v2.cloudClips")) }
                            Text(date, format: .dateTime.year().month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                ModalDescription(key: "sync.v2.accountSwitchHelp")
            }
        }
    }

    private func usageRow(_ key: String, bytes: Int64) -> some View {
        LabeledContent { Text(bytes, format: .byteCount(style: .file)).monospacedDigit() } label: {
            Text(verbatim: language.localized(key))
        }
    }
}
