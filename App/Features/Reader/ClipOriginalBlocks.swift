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
    @EnvironmentObject private var store: LocalLibraryStore
    let note: Note
    let documents: [String]
    let parentSize: CGSize
    let thumbnails: MediaThumbnailStore
    private struct Removal {
        let id: UUID
        let index: Int
        let expected: [NotePart]
    }
    @State private var removal: Removal?
    @State private var dragSession = UUID()
    @State private var pendingWrite = false
    private var busy: Bool { pendingWrite || store.libraryWriteBusy }

    var body: some View {
        Group {
            if documents.count == 1, let document = documents.first {
                // A single archived page owns its native WebKit viewport. Do not
                // expand it into a second scroll view (wheel events and very tall pages).
                VStack(spacing: 0) {
                    if busy { ProgressView().controlSize(.small) }
                    insertion(at: 0)
                    if let reference = note.parts.first?.mediaFile {
                        StoredMediaCard(reference: reference, title: note.title, parentSize: parentSize, thumbnails: thumbnails)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ReaderHTMLPreview(html: document)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    insertion(at: 1)
                }
            } else {
                mergedContent
            }
        }
        .onChange(of: note.parts) { _, _ in dragSession = UUID() }
        .alert("reader.part.confirm", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { request in
            Button("common.delete", role: .destructive) {
                _ = submit { await store.removePart(from: request.id, at: request.index, expected: request.expected) }
                removal = nil
            }
            Button("common.cancel", role: .cancel) { removal = nil }
        }
    }

    private var mergedContent: some View {
        ReaderScrollView {
            LazyVStack(spacing: LayoutMetrics.small) {
                if busy { ProgressView().controlSize(.small) }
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
                                    _ = submit { await store.movePart(in: note.id, from: index, to: index - 1, expected: note.parts) }
                                } label: {
                                    Label("reader.part.up", systemImage: "chevron.up").labelStyle(.iconOnly)
                                }.buttonStyle(.borderless).disabled(busy || index == 0)
                                Button {
                                    _ = submit { await store.movePart(in: note.id, from: index, to: index + 2, expected: note.parts) }
                                } label: {
                                    Label("reader.part.down", systemImage: "chevron.down").labelStyle(.iconOnly)
                                }.buttonStyle(.borderless).disabled(busy || index == documents.count - 1)
                                Button(role: .destructive) {
                                    removal = Removal(id: note.id, index: index, expected: note.parts)
                                } label: {
                                    Label("reader.part.remove", systemImage: "trash").labelStyle(.iconOnly)
                                }.buttonStyle(.borderless).disabled(busy)
                            }.padding(LayoutMetrics.small)
                        }
                        if let reference = note.parts[index].mediaFile {
                            StoredMediaCard(reference: reference, title: note.parts[index].text, parentSize: parentSize, thumbnails: thumbnails)
                        } else {
                            ClipOriginalBlock(html: documents[index])
                        }
                    }
                    insertion(at: index + 1)
                }
            }.padding(LayoutMetrics.medium)
        }
    }

    /// DropDestination reports acceptance synchronously, not persistence.
    /// Reserve locally before launching work; the store reports a failed
    /// transaction via its existing error alert. Never optimistically edit.
    private func submit(_ operation: @escaping @MainActor () async -> Bool) -> Bool {
        guard !busy else { return false }
        pendingWrite = true
        dragSession = UUID()
        Task {
            defer { pendingWrite = false }
            _ = await operation()
        }
        return true
    }

    private func insertion(at index: Int) -> some View {
        ClipInsertionZone(enabled: !busy) { source in
            guard !busy, (0...note.parts.count).contains(index) else { return false }
            if let part = source.partIndex {
                guard source.id == note.id, source.session == dragSession,
                      note.parts.indices.contains(part), index != part, index != part + 1 else { return false }
                return submit { await store.movePart(in: note.id, from: part, to: index, expected: note.parts) }
            }
            guard source.id != note.id else { return false }
            return submit { await store.insertParts(from: source.id, into: note.id, at: index, expected: note.parts) }
        }
    }
}

private struct ClipInsertionZone: View {
    let enabled: Bool
    let insert: (ClipDragReference) -> Bool
    @State private var targeted = false
    var body: some View {
        Rectangle()
            .fill(targeted ? Color.accentColor : Color.clear)
            .frame(height: targeted ? 3 : 1)
            .frame(height: 16)
            .contentShape(Rectangle())
            .dropDestination(for: ClipDragReference.self) { items, _ in
                guard enabled, items.count == 1, let source = items.first else { return false }
                return insert(source)
            } isTargeted: { targeted = enabled && $0 }
            .onChange(of: enabled) { _, value in if !value { targeted = false } }
            .accessibilityLabel(Text("reader.part.insert"))
    }
}

private struct ClipOriginalBlock: View {
    let html: String
    @State private var height: CGFloat = 320
    @State private var fitsContent = true
    var body: some View {
        ReaderHTMLPreview(html: html, onSize: { value in
            fitsContent = value <= 100000
            let bounded = min(100000, value)
            if abs(height - bounded) > 0.5 { height = bounded }
        }, forwardVerticalWheel: fitsContent)
            .environment(\.readerScrollHandler, nil)
            .frame(height: height)
    }
}
