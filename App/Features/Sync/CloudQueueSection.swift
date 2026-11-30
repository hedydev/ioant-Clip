import SwiftUI

/// The queue exists independently of the current library list. A confirmed
/// action is bound to this account and exact durable operation snapshot.
struct CloudQueueSection: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let account: SyncAccount
    @State private var rows: [ClipLocalRepository.CloudQueueRow] = []
    @State private var loaded = false
    @State private var failed = false
    @State private var pending: Confirmation?
    @State private var result: LocalLibraryStore.QueueResult?

    private struct Confirmation {
        let row: ClipLocalRepository.CloudQueueRow
        let action: LocalLibraryStore.QueueAction
    }

    var body: some View {
        ModalSection(title:"sync.v2.queue") {
            ModalDescription(key:"sync.v2.queueDescription")
            Button(language.localized("sync.v2.refreshQueue")) { Task { await reload() } }
                .disabled(store.cloudBusy)
                .accessibilityIdentifier("clip-v2-queue-refresh")
            if failed { ModalDescription(key:"sync.v2.cloudError") }
            if loaded && rows.isEmpty && !failed { Text(verbatim: language.localized("sync.v2.queueEmpty")).foregroundStyle(.secondary) }
            ForEach(rows) { row in
                HStack(alignment:.top) {
                    VStack(alignment:.leading,spacing:4) {
                        if let title = row.title { Text(verbatim:title).lineLimit(2) }
                        else { Text(verbatim: language.localized("sync.v2.unknownClip")) }
                        Text(verbatim: language.localized(kind(row.kind))).font(.caption)
                        if let activity = store.cloudActivity, activity.clipID == row.clipID {
                            CloudActivityLabel(activity:activity)
                        } else {
                            Text(verbatim: language.localized(status(row.state))).font(.caption)
                                .foregroundStyle(row.state == .reconciliationRequired(row.id) ? Color.orange : .secondary)
                        }
                        if !row.localExists { Text(verbatim: language.localized("sync.v2.localAbsent")).font(.caption).foregroundStyle(.secondary) }
                        Text(verbatim:row.id.uuidString).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer(minLength:0)
                    Menu {
                        switch row.state {
                        case .pending:
                            actionButton(.resume,row)
                            actionButton(.cancelLocal,row)
                        case .stalePending:
                            actionButton(.cancelLocal,row)
                        case .reconciliationRequired:
                            actionButton(.check,row)
                            actionButton(.fence,row)
                        default: EmptyView()
                        }
                    } label: { Image(systemName:"ellipsis.circle") }
                    .disabled(store.cloudBusy)
                    .accessibilityLabel(Text(verbatim: language.localized("sync.v2.queue")))
                }
                Divider()
            }
            if rows.count == 40 { ModalDescription(key:"sync.v2.queueLimit") }
            if let result { ModalDescription(key:result.key) }
        }
        .task(id:store.listRevision) { await reload() }
        .onChange(of: store.cloudActivity?.clipID) { _, _ in Task { await reload() } }
        .confirmationDialog(Text(verbatim: language.localized(pending?.action.title ?? "sync.v2.queue")),
                            isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),
                            titleVisibility:.visible,presenting:pending) { exact in
            Button(language.localized(exact.action.title)) {
                Task {
                    pending = nil
                    result = await store.performQueueAction(account:account,expected:exact.row,action:exact.action)
                    await reload()
                }
            }.disabled(store.cloudBusy)
            Button(language.localized("common.cancel"),role:.cancel) {}
        } message: { exact in Text(verbatim: language.localized(exact.action.message)) }
    }

    private func reload() async {
        do {
            let next = try await store.loadCloudQueue(account:account)
            guard !Task.isCancelled, store.activeCloudAccount == account else { return }
            rows = next
            failed = false
            loaded = true
        } catch {
            guard !Task.isCancelled else { return }
            rows = []
            failed = true
        }
    }

    private func actionButton(_ action: LocalLibraryStore.QueueAction,_ row: ClipLocalRepository.CloudQueueRow) -> some View {
        Button(language.localized(action.title)) { pending = .init(row:row,action:action) }
    }

    private func kind(_ value: ClipCloudIntent.Kind) -> String {
        switch value {
        case .publish: "sync.v2.publishClip"
        case .withdraw,.delete: "sync.v2.withdrawClip"
        }
    }

    private func status(_ value: ClipCloudLocalState) -> String {
        switch value {
        case .pending: "sync.v2.pendingClip"
        case .stalePending: "sync.v2.staleQueue"
        case .reconciliationRequired: "sync.v2.reconcileNeeded"
        default: "sync.v2.cloudError"
        }
    }
}
