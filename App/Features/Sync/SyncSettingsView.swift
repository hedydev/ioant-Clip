import SwiftUI

struct SyncSettingsView: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    var parentSize: CGSize = PresentationMetrics.mainDefault
    @State private var showingPaywall = false
    @State private var confirmConnect = false
    @State private var accountVerification = "sync.v2.accountChecking"

    var body: some View {
        ModalScrollPage {
            localCard
            cloudCard
            ModalDescription(key: "sync.v2.localFirst")
        }
        .sheet(isPresented: $showingPaywall) {
            PurchasePaywallSheet(entry: .cloudStorage, parentSize: parentSize)
        }
        .task(id: store.activeCloudAccount) {
            accountVerification = "sync.v2.accountChecking"
            guard let account = store.activeCloudAccount, store.cloudAvailable else { return }
            let result = await store.verifyV2CloudAccount(account)
            guard !Task.isCancelled, store.activeCloudAccount == account else { return }
            accountVerification = result
            if result == "sync.v2.accountVerified", store.cloudUsage == nil, !store.cloudBusy {
                await store.refreshV2CloudUsage()
            }
        }
        .confirmationDialog(Text(verbatim: language.localized("sync.consent.title")), isPresented: $confirmConnect, titleVisibility: .visible) {
            Button(language.localized("sync.connect")) { Task { await store.connectV2Cloud() } }
            Button(language.localized("common.cancel"), role: .cancel) {}
        } message: { Text(verbatim: language.localized("sync.v2.connectConsent")) }
    }

    private var localCard: some View {
        StorageOverviewCard {
            Label { Text(verbatim: language.localized("sync.storage.local")) } icon: { Image(systemName: "internaldrive") }
                .font(.headline)
            let root = store.root
            StorageUsageRow(label: "sync.usage.local", revision: store.listRevision, prominent: true) {
                try StorageUsage.localBytes(libraryURL: root.appendingPathComponent("library-v2.sqlite3"))
            }
            LabeledContent {
                Text(store.totalCount, format: .number).monospacedDigit()
            } label: { Text(verbatim: language.localized("settings.purchase.localClips")) }
            Divider()
            storageLink("sync.usage.details", icon: "list.bullet") {
                ModalScrollPage { LocalStorageSection() }
            }
        }
        .accessibilityIdentifier("clip-local-storage-card")
    }

    private var cloudCard: some View {
        StorageOverviewCard {
            HStack {
                Label { Text(verbatim: language.localized("sync.icloud")) } icon: { Image(systemName: "icloud") }
                    .font(.headline)
                Spacer(minLength: 0)
                if store.cloudConnected {
                    Label { Text(verbatim: language.localized("sync.v2.accountCurrent")) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        .font(.caption)
                } else {
                    Text(verbatim: language.localized(store.activeCloudAccount == nil ? "sync.disconnected" : accountVerification))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if store.cloudAvailable, let account = store.activeCloudAccount {
                connectedContent(account)
            } else {
                ModalDescription(key: store.cloudAvailable ? "sync.overview.cloudDescription" : "sync.v2.pending")
                if store.cloudAvailable {
                    if store.permitsCloudActivation {
                        Button(language.localized("sync.connect")) { confirmConnect = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.cloudBusy)
                            .accessibilityIdentifier("clip-v2-cloud-connect")
                    } else {
                        ModalDescription(key: "settings.purchase.cloudRequired")
                        Button(language.localized("settings.purchase.upgrade")) { showingPaywall = true }
                            .buttonStyle(ClipProButtonStyle())
                            .accessibilityIdentifier("clip-pro-cloud-entry")
                    }
                }
                if !store.cloudAccountHistory.entries.isEmpty {
                    storageLink("sync.overview.advanced", icon: "slider.horizontal.3") {
                        ModalScrollPage { CloudStorageAdvancedView(account: nil) }
                    }
                }
            }
            if let issue = store.cloudIssue { ModalDescription(key: issue) }
        }
        .accessibilityIdentifier("clip-icloud-storage-card")
    }

    @ViewBuilder private func connectedContent(_ account: SyncAccount) -> some View {
        if !store.permitsCloudActivation {
            ModalDescription(key: "settings.purchase.cloudRecoveryOnly")
            Button(language.localized("settings.purchase.upgrade")) { showingPaywall = true }
                .buttonStyle(ClipProButtonStyle())
        }
        if let usage = store.cloudUsage {
            Text(usage.estimatedUsedBytes, format: .byteCount(style: .file))
                .font(.title2.weight(.medium)).monospacedDigit()
            if let budget = usage.logicalBudgetBytes, budget > 0 {
                ProgressView(value: min(1, Double(usage.estimatedUsedBytes) / Double(budget)))
                LabeledContent {
                    Text(budget, format: .byteCount(style: .binary)).monospacedDigit()
                } label: { Text(verbatim: language.localized("sync.v2.budget")) }
                .font(.caption)
            }
            LabeledContent {
                Text(usage.synchronizedClips, format: .number).monospacedDigit()
            } label: { Text(verbatim: language.localized("sync.v2.cloudClips")) }
            ModalDescription(key: "sync.v2.estimateNotice")
        } else {
            Text(verbatim: language.localized(store.cloudBusy ? "sync.checking" : "sync.usage.unavailable"))
                .font(.callout).foregroundStyle(.secondary)
        }
        if let activity = store.cloudActivity {
            CloudActivityLabel(activity: activity)
        } else if store.cloudBusy {
            ProgressView().controlSize(.small)
        } else if store.cloudConnected && store.cloudIssue == nil {
            LabeledContent { Text(verbatim: language.localized("sync.overview.idle")) } label: {
                Text(verbatim: language.localized("sync.overview.status"))
            }
        }
        Divider()
        storageLink("sync.v2.catalog", icon: "icloud.and.arrow.down") {
            ModalScrollPage { CloudCatalogSection(account: account).id(account) }
        }
        Divider()
        storageLink("sync.v2.queue", icon: "arrow.triangle.2.circlepath") {
            ModalScrollPage { CloudQueueSection(account: account).id(account) }
        }
        Divider()
        storageLink("sync.overview.cloudSettings", icon: "gearshape") {
            ModalScrollPage { CloudStorageAccountView(account: account).id(account) }
        }
        Button {
            Task { await store.refreshV2CloudUsage() }
        } label: {
            Label { Text(verbatim: language.localized("sync.v2.refreshUsage")) } icon: { Image(systemName: "arrow.clockwise") }
        }
        .disabled(store.cloudBusy)
    }

    private func storageLink<Destination: View>(_ key: String, icon: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination().navigationTitle(Text(verbatim: language.localized(key)))
        } label: {
            Label { Text(verbatim: language.localized(key)) } icon: { Image(systemName: icon) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

private struct StorageOverviewCard<Content: View>: View {
    @Environment(\.clipTheme) private var theme
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.medium) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(LayoutMetrics.large)
        .background(theme.panelSurface, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.divider, lineWidth: 1) }
    }
}
