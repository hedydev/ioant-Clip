import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable

struct ClipDragReference: Codable, Transferable {
    let id: UUID
    var partIndex: Int? = nil
    var session: UUID? = nil
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.ioant.clip.drag-reference"))
    }
}

struct ClipOriginalBlocks: View {
    @EnvironmentObject private var store: LibraryStore
    let note: Note
    let documents: [String]
    private struct Removal {
        let id: UUID
        let index: Int
        let expected: [NotePart]
    }
    @State private var removal: Removal?
    @State private var dragSession = UUID()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: LayoutMetrics.small) {
                insertion(at: 0)
                ForEach(documents.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 0) {
                        if documents.count > 1 {
                            HStack {
                                Image(systemName: "line.3.horizontal")
                                    .foregroundStyle(.secondary)
                                    .padding(LayoutMetrics.xSmall)
                                    .contentShape(Rectangle())
                                    .draggable(ClipDragReference(id: note.id, partIndex: index, session: dragSession))
                                    .accessibilityLabel(Text("reader.part.reorder"))
                                Text(verbatim: "\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                if let source = note.parts[index].sourceURL, let host = URL(string: source)?.host {
                                    Text(verbatim: host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    _ = store.movePart(in: note.id, from: index, to: index - 1, expected: note.parts)
                                } label: {
                                    Label("reader.part.up", systemImage: "chevron.up").labelStyle(.iconOnly)
                                }.buttonStyle(.borderless).disabled(index == 0)
                                Button {
                                    _ = store.movePart(in: note.id, from: index, to: index + 2, expected: note.parts)
                                } label: {
                                    Label("reader.part.down", systemImage: "chevron.down").labelStyle(.iconOnly)
                                }.buttonStyle(.borderless).disabled(index == documents.count - 1)
                                Button(role: .destructive) {
                                    removal = Removal(id: note.id, index: index, expected: note.parts)
                                } label: {
                                    Label("reader.part.remove", systemImage: "trash").labelStyle(.iconOnly)
                                }.buttonStyle(.borderless)
                            }.padding(LayoutMetrics.small)
                        }
                        ClipOriginalBlock(html: documents[index])
                            .id(documents[index])
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.2)) }
                    insertion(at: index + 1)
                }
            }.padding(LayoutMetrics.medium)
        }
        .onChange(of: note.parts) { _, _ in dragSession = UUID() }
        .alert("reader.part.confirm", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { request in
            Button("common.delete", role: .destructive) {
                _ = store.removePart(from: request.id, at: request.index, expected: request.expected)
                removal = nil
            }
            Button("common.cancel", role: .cancel) { removal = nil }
        }
    }

    private func insertion(at index: Int) -> some View {
        ClipInsertionZone { source in
            if let part = source.partIndex {
                guard source.id == note.id, source.session == dragSession else { return false }
                let moved = store.movePart(in: note.id, from: part, to: index, expected: note.parts)
                if moved { dragSession = UUID() }
                return moved
            }
            return store.insertParts(from: source.id, into: note.id, at: index, expected: note.parts)
        }
    }
}

private struct ClipInsertionZone: View {
    let insert: (ClipDragReference) -> Bool
    @State private var targeted = false
    var body: some View {
        Rectangle()
            .fill(targeted ? Color.accentColor : Color.secondary.opacity(0.12))
            .frame(height: targeted ? 3 : 1)
            .frame(height: 16)
            .contentShape(Rectangle())
            .dropDestination(for: ClipDragReference.self) { items, _ in
                guard items.count == 1, let source = items.first else { return false }
                return insert(source)
            } isTargeted: { targeted = $0 }
            .accessibilityLabel(Text("reader.part.insert"))
    }
}

private struct ClipOriginalBlock: View {
    let html: String
    @State private var height: CGFloat = 320
    var body: some View {
        ReaderHTMLPreview(html: html, onSize: { value in
            if abs(height - value) > 0.5 { height = value }
        })
            .frame(height: height)
    }
}
