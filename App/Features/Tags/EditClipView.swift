import SwiftUI

struct EditClipView: View {
    @State private var showingMarkerPaywall = false
    @Environment(\.clipTheme) private var theme
    @State private var marker: ClipMarker?
    @State private var title: String
    @State private var tags: [String]
    @State private var tagQuery = ""
    let note: Note
    let parentSize: CGSize
    @ObservedObject var store: LocalLibraryStore
    let save: (String, [String], [String: TagColor], ClipMarker?) async -> Bool
    init(note: Note, store: LocalLibraryStore, parentSize: CGSize, save: @escaping (String, [String], [String: TagColor], ClipMarker?) async -> Bool) {
        self.note = note; self.store = store; self.parentSize = parentSize; self.save = save
        _marker = State(initialValue: note.marker); _title = State(initialValue: note.title); _tags = State(initialValue: note.tags)
    }
    private var available: [String] {
        store.allTags.filter { tagQuery.isEmpty || $0.localizedStandardContains(tagQuery) }
    }
    private func isSelected(_ tag: String) -> Bool {
        tags.contains { TagColor.key($0) == TagColor.key(tag) }
    }
    private func toggle(_ tag: String) {
        if isSelected(tag) { tags.removeAll { TagColor.key($0) == TagColor.key(tag) } }
        else { tags.append(tag) }
    }
    var body: some View {
        ClipSheet(title: "editor.edit", size: .large, parentSize: parentSize, confirmTitle: "common.save", showsCancel: true, onConfirmAsync: commit) {
            ModalScrollPage {
        VStack(alignment: .leading, spacing: 7) {
            Text("editor.title").font(.headline)
            TextField("editor.title", text: $title).textFieldStyle(.roundedBorder)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
        }
        Divider()
        markerSection
        Divider()
        VStack(alignment: .leading, spacing: LayoutMetrics.medium) {
            Text("tags.choose").font(.headline)
            if !tags.isEmpty { TagChipRow(tags: tags, color: store.color(for:)) }
            TextField("tags.display.search", text: $tagQuery).textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            if available.isEmpty {
                Text(LocalizedStringKey(store.allTags.isEmpty ? "tags.empty" : "tags.display.noResults"))
                    .foregroundStyle(.secondary)
            }
            ForEach(available, id: \.self) { tag in
                Button { toggle(tag) } label: {
                    HStack {
                        TagChip(tag: tag, color: store.color(for: tag))
                        Spacer(minLength: 0)
                        Image(systemName: isSelected(tag) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected(tag) ? Color.accentColor : .secondary)
                    }
                    .frame(minHeight: ClipControlMetrics.actionTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected(tag) ? [.isSelected] : [])
            }
            NavigationLink {
                TagManagementView()
                    .navigationTitle(Text("tags.manage"))
            } label: { Label("tags.manage", systemImage: "tag") }
        }

            }
        }
        .sheet(isPresented: $showingMarkerPaywall) {
            PurchasePaywallSheet(entry: .markers, parentSize: parentSize)
        }
        .onChange(of: store.permitsMarkers) { _, permitted in
            if !permitted { marker = note.marker }
        }
    }
    private var markerSection: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.small) {
            HStack(spacing: LayoutMetrics.small) {
                Text("editor.marker").font(.headline)
                if !store.permitsMarkers {
                    Button { showingMarkerPaywall = true } label: {
                        Text(verbatim: "PRO").font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.action)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(theme.action.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(Text("settings.purchase.paywallMarkers"))
                }
            }
            HStack(spacing: LayoutMetrics.small) {
                Button { if store.permitsMarkers { marker = nil } else { showingMarkerPaywall = true } } label: {
                    Label("editor.marker.none", systemImage: "circle.slash")
                }
                .buttonStyle(.bordered)
                .tint(store.permitsMarkers && marker == nil ? .accentColor : .secondary)
                .accessibilityAddTraits(marker == nil ? [.isSelected] : [])
                ForEach(ClipMarker.Kind.allCases, id: \.self) { kind in
                    Button {
                        guard store.permitsMarkers else { showingMarkerPaywall = true; return }
                        if marker?.kind != kind { marker = ClipMarker(kind: kind, color: kind.defaultColor) }
                    } label: {
                        Label(kind.label, systemImage: kind.symbol)
                    }
                    .buttonStyle(.bordered)
                    .tint(store.permitsMarkers && marker?.kind == kind ? marker?.color.swiftUIColor ?? .accentColor : .secondary)
                    .accessibilityAddTraits(marker?.kind == kind ? [.isSelected] : [])
                }
            }
            if store.permitsMarkers, let current = marker {
                ClipColorPalette(selection: Binding(get: { marker?.color ?? current.color }, set: {
                    if store.permitsMarkers, marker?.kind == current.kind { marker?.color = $0 }
                }))
            }
        }
    }
    private func commit() async -> Bool {
        await save(title, tags, [:], store.permitsMarkers ? marker : note.marker)
    }
}
