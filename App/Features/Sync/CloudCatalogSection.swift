import SwiftUI

/// User-requested directory, not a background synchronization engine.
/// Selection is scoped to the exact displayed remote version and account.
struct CloudCatalogSection: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let account: SyncAccount
    @State private var page: ClipCloudImportWorker.RemotePage?
    @State private var selected = Set<UUID>()
    @State private var pending: Action?
    @State private var lastBatch: ClipCloudImportWorker.BatchResult?
    @State private var savedCopy = false
    @State private var withdrawn = false

    private enum Action {
        case download([ClipCloudImportWorker.Selection],large:Bool)
        case copy(ClipCloudImportWorker.Selection)
        case withdraw(ClipCloudImportWorker.Selection)
        var title: String {
            switch self {
            case .download: "sync.v2.download"
            case .copy: "sync.v2.copyRemote"
            case .withdraw: "sync.v2.withdrawClip"
            }
        }
        var message: String {
            switch self {
            case .download(_,let large): large ? "sync.v2.largeDownloadConsent" : "sync.v2.downloadConsent"
            case .copy: "sync.v2.copyConsent"
            case .withdraw: "sync.v2.withdrawRemoteConsent"
            }
        }
    }

    var body: some View {
        ModalSection(title:"sync.v2.catalog") {
            Button(language.localized("sync.v2.refreshCatalog")) { Task { await load(next:false) } }
                .disabled(store.cloudBusy)
                .accessibilityIdentifier("clip-v2-cloud-catalog")
            if let page {
                if page.rows.isEmpty {
                    Text(verbatim: language.localized("library.noClips")).foregroundStyle(.secondary)
                }
                ForEach(page.rows,id:\.id) { row in
                    rowView(row)
                    Divider()
                }
                HStack {
                    Button(language.localized("sync.v2.downloadSelected")) {
                        pending = .download(page.rows.filter { selected.contains($0.id) }.map(selection),large:false)
                    }
                    .disabled(store.cloudBusy || selected.isEmpty)
                    Spacer(minLength:0)
                    if page.nextAfter != nil {
                        Button(language.localized("sync.v2.nextPage")) { Task { await load(next:true) } }
                            .disabled(store.cloudBusy)
                    }
                }
            }
            if let batch = lastBatch {
                LabeledContent {
                    Text(batch.rows.filter { row in
                        switch row.status {
                        case .imported(.insert),.imported(.update),.imported(.recordTombstone),.imported(.unchanged): true
                        default: false
                        }
                    }.count,format:.number)
                } label: { Text(verbatim: language.localized("sync.v2.downloadCompleted")) }
                LabeledContent {
                    Text(batch.rows.filter { $0.status == .imported(.conflict) }.count,format:.number)
                } label: { Text(verbatim: language.localized("sync.v2.conflicts")) }
                LabeledContent {
                    Text(batch.rows.filter { $0.status == .deferredBudget || $0.status == .remoteChanged }.count,format:.number)
                } label: { Text(verbatim: language.localized("sync.v2.downloadDeferred")) }
                ModalDescription(key:"sync.v2.refreshAfterAction")
            }
            if savedCopy { ModalDescription(key:"sync.v2.copySaved") }
            if withdrawn { ModalDescription(key:"sync.v2.withdrawDone") }
        }
        .confirmationDialog(Text(verbatim: language.localized(pending?.title ?? "sync.v2.catalog")),
                            isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),
                            titleVisibility:.visible,presenting:pending) { action in
            Button(language.localized(action.title)) { Task { await perform(action) } }
                .disabled(store.cloudBusy)
            Button(language.localized("common.cancel"),role:.cancel) {}
        } message: { action in Text(verbatim: language.localized(action.message)) }
    }

    private func selection(_ row: ClipCloudImportWorker.RemoteRow) -> ClipCloudImportWorker.Selection {
        .init(id:row.id,version:row.version)
    }

    private func status(_ row: ClipCloudImportWorker.RemoteRow) -> String {
        switch row.decision {
        case .insert: "sync.v2.remoteOnly"
        case .update: "sync.v2.remoteUpdate"
        case .recordTombstone: "sync.v2.remoteRemoved"
        case .unchanged: "sync.v2.synced"
        case .conflict: "sync.v2.conflicts"
        }
    }

    private func canDownload(_ row: ClipCloudImportWorker.RemoteRow) -> Bool {
        row.decision == .insert || row.decision == .update || row.decision == .recordTombstone
    }

    private func rowView(_ row: ClipCloudImportWorker.RemoteRow) -> some View {
        HStack(alignment:.top) {
            if canDownload(row) {
                Button {
                    if selected.contains(row.id) { selected.remove(row.id) }
                    else { selected.insert(row.id) }
                } label: {
                    Image(systemName:selected.contains(row.id) ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.plain)
                .disabled(store.cloudBusy)
                .accessibilityLabel(Text(verbatim: language.localized("sync.v2.downloadSelected")))
                .accessibilityAddTraits(selected.contains(row.id) ? [.isSelected] : [])
            }
            VStack(alignment:.leading,spacing:4) {
                if let title = row.title { Text(verbatim:title).lineLimit(2) }
                else { Text(verbatim: language.localized("sync.v2.remoteRemoved")) }
                if let activity = store.cloudActivity, activity.clipID == row.id {
                    CloudActivityLabel(activity:activity)
                } else {
                    Text(verbatim: language.localized(status(row))).font(.caption).foregroundStyle(.secondary)
                }
                if let date = row.createdAt { Text(date,format:.dateTime.year().month().day()).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength:0)
            Menu {
                if canDownload(row) {
                    Button(language.localized("sync.v2.download")) { pending = .download([selection(row)],large:true) }
                }
                if row.decision == .conflict && row.disposition == .synchronized {
                    Button(language.localized("sync.v2.copyRemote")) { pending = .copy(selection(row)) }
                }
                if row.disposition == .synchronized {
                    Button(language.localized("sync.v2.withdrawClip"),role:.destructive) { pending = .withdraw(selection(row)) }
                }
            } label: { Image(systemName:"ellipsis.circle") }
            .disabled(store.cloudBusy || (!canDownload(row) && row.disposition != .synchronized))
            .accessibilityLabel(Text(verbatim: language.localized("sync.v2.catalog")))
        }
    }

    private func load(next: Bool) async {
        let generation = next ? page?.generation : nil
        let cursor = next ? page?.nextAfter : nil
        selected.removeAll()
        lastBatch = nil
        savedCopy = false
        withdrawn = false
        page = await store.loadRemoteCloudPage(account:account,generation:generation,after:cursor)
    }

    private func perform(_ action: Action) async {
        pending = nil
        selected.removeAll()
        lastBatch = nil
        savedCopy = false
        withdrawn = false
        switch action {
        case .download(let selections,let large):
            lastBatch = await store.downloadRemoteClips(account:account,selections:selections,singleLargeClip:large)
        case .copy(let selection):
            savedCopy = await store.saveRemoteConflictCopy(account:account,selection:selection)
        case .withdraw(let selection):
            withdrawn = await store.withdrawRemoteClip(account:account,selection:selection)
        }
        // The prior remote generation and local decisions may now be stale.
        page = nil
    }
}

struct CloudCleanupSection: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    let account: SyncAccount
    @State private var preview: ClipCloudCleanupPreview?
    @State private var confirm = false
    @State private var completed = false

    var body: some View {
        ModalSection(title:"sync.v2.cloudCleanup") {
            ModalDescription(key:"sync.v2.cloudCleanupDescription")
            Button(language.localized("sync.v2.previewCleanup")) {
                Task {
                    completed = false
                    preview = await store.previewV2CloudCleanup(account:account)
                }
            }
            .disabled(store.cloudBusy)
            .accessibilityIdentifier("clip-v2-cloud-cleanup-preview")
            if let preview {
                LabeledContent {
                    Text(preview.assets.count,format:.number)
                } label: { Text(verbatim: language.localized("sync.v2.cleanupAssets")) }
                LabeledContent {
                    Text(preview.estimatedAssetBytes,format:.byteCount(style:.file)).monospacedDigit()
                } label: { Text(verbatim: language.localized("sync.v2.cleanupBytes")) }
                Button(language.localized("sync.v2.cloudCleanup"),role:.destructive) { confirm = true }
                    .disabled(store.cloudBusy || preview.assets.isEmpty)
            }
            if completed { ModalDescription(key:"sync.v2.cleanupDone") }
        }
        .confirmationDialog(Text(verbatim: language.localized("sync.v2.cloudCleanup")),isPresented:$confirm,titleVisibility:.visible,presenting:preview) { exact in
            Button(language.localized("sync.v2.cloudCleanup"),role:.destructive) {
                Task {
                    preview = nil
                    completed = await store.confirmV2CloudCleanup(exact)
                }
            }.disabled(store.cloudBusy)
            Button(language.localized("common.cancel"),role:.cancel) {}
        } message: { _ in Text(verbatim: language.localized("sync.v2.cloudCleanupConsent")) }
    }
}
