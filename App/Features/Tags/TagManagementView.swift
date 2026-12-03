import SwiftUI

/// Global tag definitions are edited independently of any individual clip.
struct TagManagementView: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @AppStorage("ioant.clip.library.visibleTags.v1") private var storedPreference = ""
    var visiblePreference: Binding<String>? = nil
    @State private var query = ""
    @State private var showTagPaywall = false

    private var preference: Binding<String> { visiblePreference ?? $storedPreference }
    private var visible: [String] { VisibleLibraryTags.resolve(preference.wrappedValue, available: store.allTags) }
    private var matches: [ClipLocalRepository.TagDefinition] {
        store.tagDefinitions.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ModalScrollPage {
            if store.cloudConnected {
                HStack {
                    if store.tagSyncBusy {
                        ProgressView().controlSize(.small)
                        Text("sync.running").font(.caption)
                    } else if let issue = store.tagSyncIssue {
                        Text(LocalizedStringKey(issue)).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Label("tags.syncEnabled",systemImage:"icloud").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    Button { Task { await store.syncIndependentTags() } } label: {
                        Image(systemName:"arrow.clockwise")
                    }.disabled(store.tagSyncBusy || store.cloudBusy)
                    .accessibilityLabel(Text("tags.syncNow"))
                }
            }
            HStack {
                TextField("tags.display.search", text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                if store.customTagLimitReached {
                    Button { showTagPaywall = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").clipActionLabel()
                            Text(verbatim: "PRO").font(.caption2).foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("settings.purchase.paywallTagLimit"))
                } else {
                    NavigationLink {
                        ModalScrollPage { TagDefinitionEditor(original:nil, visiblePreference:preference) }
                            .navigationTitle(Text("tags.new"))
                    } label: { Label("tags.new", systemImage:"plus").labelStyle(.iconOnly).clipActionLabel() }
                    .accessibilityLabel(Text("tags.new"))
                }
            }
            if let limit = store.customTagLimit {
                Text("\(store.tagDefinitions.count)/\(limit)").font(.caption).foregroundStyle(.secondary)
            }
            if matches.isEmpty {
                Text(LocalizedStringKey(store.tagDefinitions.isEmpty ? "tags.empty" : "tags.display.noResults"))
                    .foregroundStyle(.secondary)
            }
            ForEach(matches) { tag in
                NavigationLink {
                    ModalScrollPage { TagDefinitionEditor(original:tag, visiblePreference:preference) }
                        .navigationTitle(Text("tags.edit"))
                } label: {
                    HStack(spacing:LayoutMetrics.medium) {
                        TagChip(tag: tag.name, color: tag.color)
                        Spacer(minLength:0)
                        if visible.contains(where:{ TagColor.key($0) == TagColor.key(tag.name) }) {
                            Image(systemName:"pin").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(tag.clipCount,format:.number).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(minHeight:ClipControlMetrics.actionTarget)
                    .contentShape(Rectangle())
                }
                Divider()
            }
        }
        .sheet(isPresented: $showTagPaywall) {
            PurchasePaywallSheet(entry: .tagLimit, parentSize: PresentationMetrics.mainDefault)
        }
    }
}

private struct TagDefinitionEditor: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @Environment(\.dismiss) private var dismiss
    let original: ClipLocalRepository.TagDefinition?
    @Binding var visiblePreference: String
    @State private var name: String
    @State private var color: TagColor
    @State private var pinned = false
    @State private var confirmDelete = false
    @State private var saving = false
    @State private var issue: String?
    @State private var showTagPaywall = false

    init(original: ClipLocalRepository.TagDefinition?, visiblePreference: Binding<String>) {
        self.original = original
        self._visiblePreference = visiblePreference
        self._name = State(initialValue:original?.name ?? "")
        self._color = State(initialValue:original?.color ?? .gray)
    }
    private var trimmed: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var visibleKeys: Set<String> {
        Set(VisibleLibraryTags.resolve(visiblePreference,available:store.allTags).map(TagColor.key))
    }
    private var canPin: Bool {
        pinned || visibleKeys.count < VisibleLibraryTags.limit ||
            original.map { visibleKeys.contains(TagColor.key($0.name)) } == true
    }
    var body: some View {
        Group {
        ModalSection(title:"tags.name") {
            TextField("tags.name",text:$name).textFieldStyle(.roundedBorder).autocorrectionDisabled()
        }
        ModalSection(title:"tags.color") { ClipColorPalette(selection:$color) }
        Toggle("tags.display",isOn:$pinned).disabled(!canPin)
        Text("tags.display.limit \(VisibleLibraryTags.limit)").font(.caption).foregroundStyle(.secondary)
        if let original {
            LabeledContent { Text(original.clipCount,format:.number) } label: { Text("library.all") }
        }
        if let issue { Text(LocalizedStringKey(issue)).foregroundStyle(.secondary) }
        Button("common.save") { Task { await save() } }
            .buttonStyle(.borderedProminent)
            .disabled(trimmed.isEmpty || saving || store.libraryWriteBusy)
        if original != nil {
            Button("common.delete",role:.destructive) { confirmDelete = true }
                .disabled(saving || store.libraryWriteBusy)
        }
        }
            .task {
                pinned = original.map { visibleKeys.contains(TagColor.key($0.name)) } ?? false
            }
            .sheet(isPresented: $showTagPaywall) {
                PurchasePaywallSheet(entry: .tagLimit, parentSize: PresentationMetrics.mainDefault)
            }
            .confirmationDialog(Text("tags.deleteConfirm"),isPresented:$confirmDelete,titleVisibility:.visible) {
                Button("common.delete",role:.destructive) { Task { await delete() } }
                Button("common.cancel",role:.cancel) {}
            }
    }
    private func save() async {
        guard !saving else { return }
        saving = true; defer { saving = false }
        var keys = visibleKeys
        let newName = trimmed, newColor = color
        let ok: Bool
        if let original {
            keys.remove(TagColor.key(original.name))
            ok = await store.updateTag(original,name:newName,color:newColor)
        } else {
            if store.customTagLimitReached { showTagPaywall = true; return }
            ok = await store.createTag(name:newName,color:newColor)
            if store.error?.key == "settings.purchase.tagLimitReached" {
                store.error = nil; showTagPaywall = true; return
            }
        }
        guard ok else { issue = "tags.saveFailed"; return }
        if pinned && keys.count < VisibleLibraryTags.limit { keys.insert(TagColor.key(newName)) }
        visiblePreference = VisibleLibraryTags.preference(for:keys)
        dismiss()
    }
    private func delete() async {
        guard let original,!saving else { return }
        saving = true; defer { saving = false }
        var keys = visibleKeys
        guard await store.deleteTag(original) else { issue = "tags.deleteFailed"; return }
        keys.remove(TagColor.key(original.name))
        visiblePreference = VisibleLibraryTags.preference(for:keys)
        dismiss()
    }
}
