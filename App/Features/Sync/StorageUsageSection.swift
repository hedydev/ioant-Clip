import SwiftUI

struct LocalStorageSection: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @EnvironmentObject private var language: LanguagePreferences
    @State private var expanded = false
    @State private var confirmCleanup = false

    var body: some View {
        let root = store.root
        ModalSection(title: "sync.storage.local") {
            StorageUsageRow(label: "sync.usage.local", revision: store.listRevision) {
                try StorageUsage.localBytes(libraryURL: root.appendingPathComponent("library-v2.sqlite3"))
            }
            DisclosureGroup(isExpanded: $expanded) {
                if expanded {
                    StorageUsageRow(label: "sync.v2.referenced", revision: store.listRevision) {
                        try ClipLocalRepository(root: root, create: false).usage().referencedBytes
                    }
                    StorageUsageRow(label: "sync.v2.unreferenced", revision: store.listRevision) {
                        try ClipLocalRepository(root: root, create: false).usage().retainedUnreferencedBytes
                    }
                }
            } label: { Text(verbatim: language.localized("sync.usage.details")) }
            if store.cleanupScheduled {
                ModalDescription(key: "sync.v2.cleanupScheduled")
                Button(language.localized("sync.v2.cleanupCancel")) { store.setCleanupScheduled(false) }
            } else {
                Button(language.localized("sync.v2.cleanup")) { confirmCleanup = true }
            }
        }
        .confirmationDialog(Text(verbatim: language.localized("sync.v2.cleanup")),isPresented:$confirmCleanup,titleVisibility:.visible) {
            Button(language.localized("sync.v2.cleanup"),role:.destructive) { store.setCleanupScheduled(true) }
            Button(language.localized("common.cancel"),role:.cancel) {}
        } message: {
            Text(verbatim: language.localized("sync.v2.cleanupDescription"))
        }
    }
}

struct StorageUsageRow<Revision: Equatable>: View {
    @EnvironmentObject private var language: LanguagePreferences
    @State private var bytes: Int64?
    @State private var loading = true
    let label: String
    let revision: Revision
    var prominent = false
    let read: @Sendable () throws -> Int64?

    var body: some View {
        Group {
            if prominent {
                VStack(alignment: .leading, spacing: LayoutMetrics.xSmall) {
                    value.font(.title2.weight(.medium))
                    Text(verbatim: language.localized(label)).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabeledContent { value } label: { Text(verbatim: language.localized(label)) }
            }
        }
        .task(id: revision) {
            let result = await storageRead(read) ?? nil
            guard !Task.isCancelled else { return }
            bytes = result
            loading = false
        }
    }

    @ViewBuilder private var value: some View {
        if loading {
            ProgressView().controlSize(.small)
        } else if let bytes {
            Text(bytes, format: .byteCount(style: .file)).monospacedDigit()
        } else {
            Text(verbatim: language.localized("sync.usage.unavailable")).foregroundStyle(.secondary)
        }
    }
}

private func storageRead<Result: Sendable>(_ read: @escaping @Sendable () throws -> Result) async -> Result? {
    let worker = Task.detached(priority: .utility) { try read() }
    return await withTaskCancellationHandler {
        try? await worker.value
    } onCancel: {
        worker.cancel()
    }
}
