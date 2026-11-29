import SwiftUI

struct EditClipView: View {
    @State private var marker: ClipMarker?
    @State private var title: String
    @State private var tags: [String]
    @State private var newTag = ""
    @State private var newColor: TagColor = .gray
    @State private var changes: [String: TagColor] = [:]
    let note: Note
    let parentSize: CGSize
    let store: LocalLibraryStore
    let save: (String, [String], [String: TagColor], ClipMarker?) async -> Bool
    init(note: Note, store: LocalLibraryStore, parentSize: CGSize, save: @escaping (String, [String], [String: TagColor], ClipMarker?) async -> Bool) {
        self.note = note; self.store = store; self.parentSize = parentSize; self.save = save
        _marker = State(initialValue: note.marker); _title = State(initialValue: note.title); _tags = State(initialValue: note.tags)
    }
    private var name: String { newTag.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var available: [String] { store.allTags.filter { candidate in !tags.contains { TagColor.key($0) == TagColor.key(candidate) } } }
    private var suggestions: [String] { TagSuggestions.forNote(Note(title: title, tags: tags, parts: note.parts), existingTags: store.allTags) }
    private func color(_ tag: String) -> TagColor { changes[TagColor.key(tag)] ?? store.color(for: tag) }
    private func add(_ tag: String, chosen: TagColor? = nil) {
        let canonical = store.allTags.first { TagColor.key($0) == TagColor.key(tag) } ?? tag
        guard !TagColor.key(canonical).isEmpty, !tags.contains(where: { TagColor.key($0) == TagColor.key(canonical) }) else { return }
        tags.append(canonical)
        if let chosen { changes[TagColor.key(canonical)] = chosen }
        newTag = ""; newColor = .gray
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
        VStack(alignment: .leading, spacing: 8) {
            Text("tags.title").font(.headline)
            if tags.isEmpty { Text("tags.empty").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(tags, id: \.self) { tag in
                HStack {
                    TagChip(tag: tag, color: color(tag))
                    Spacer()
                    ClipCustomColorPicker(selection: Binding(get: { color(tag) }, set: { changes[TagColor.key(tag)] = $0 }))
                    Button {
                        tags.removeAll { TagColor.key($0) == TagColor.key(tag) }
                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("tags.remove \(tag)"))
                }
            }
            ModalDescription(key: "tags.shared")
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("tags.new").font(.headline)
            HStack {
                TextField("tags.name", text: $newTag).textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit { add(name, chosen: store.allTags.contains { TagColor.key($0) == TagColor.key(name) } ? nil : newColor) }
                Button("common.add") { add(name, chosen: store.allTags.contains { TagColor.key($0) == TagColor.key(name) } ? nil : newColor) }.disabled(name.isEmpty)
            }
            ClipColorPalette(selection: $newColor)
        }
        if !suggestions.isEmpty {
            choices("tags.suggested", values: suggestions)
            ModalDescription(key: "tags.rules")
        }
        if !available.isEmpty { choices("tags.existing", values: available) }

            }
        }
    }
    private var markerSection: some View {
        VStack(alignment: .leading, spacing: LayoutMetrics.small) {
            Text("editor.marker").font(.headline)
            HStack(spacing: LayoutMetrics.small) {
                Button { marker = nil } label: {
                    Label("editor.marker.none", systemImage: "circle.slash")
                }
                .buttonStyle(.bordered)
                .tint(marker == nil ? .accentColor : .secondary)
                .accessibilityAddTraits(marker == nil ? [.isSelected] : [])
                ForEach(ClipMarker.Kind.allCases, id: \.self) { kind in
                    Button {
                        if marker?.kind != kind { marker = ClipMarker(kind: kind, color: kind.defaultColor) }
                    } label: {
                        Label(kind.label, systemImage: kind.symbol)
                    }
                    .buttonStyle(.bordered)
                    .tint(marker?.kind == kind ? marker?.color.swiftUIColor ?? .accentColor : .secondary)
                    .accessibilityAddTraits(marker?.kind == kind ? [.isSelected] : [])
                }
            }
            if let current = marker {
                ClipColorPalette(selection: Binding(get: { marker?.color ?? current.color }, set: {
                    if marker?.kind == current.kind { marker?.color = $0 }
                }))
            }
        }
    }
    private func commit() async -> Bool {
        if !name.isEmpty {
            add(name, chosen: store.allTags.contains { TagColor.key($0) == TagColor.key(name) } ? nil : newColor)
        }
        return await save(title, tags, changes.filter { key, _ in tags.contains { TagColor.key($0) == key } }, marker)
    }
    private func choices(_ heading: LocalizedStringKey, values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(values, id: \.self) { tag in
                    Button { add(tag) } label: {
                        HStack(spacing: 4) { Image(systemName: "plus").font(.caption); TagChip(tag: tag, color: color(tag)) }
                    }.buttonStyle(.bordered)
                }
            }
        }
    }
}
