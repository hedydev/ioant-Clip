import SwiftUI
import UniformTypeIdentifiers
import WebKit
import PDFKit

struct ClipExportMenu: View {
    @EnvironmentObject private var store: LibraryStore
    let note: Note
    @State private var file: ClipExportFile?
    @State private var exporting = false
    @State private var busy = false
    @State private var shareURL: URL?
    @State private var sharePresented = false

    var body: some View {
        Menu {
            Button { prepare(.pdf) } label: { Label("reader.export.pdf", systemImage: "doc.richtext") }
            Button { prepare(.html) } label: { Label("reader.export.html", systemImage: "globe") }
                .disabled(note.parts.count != 1)
            Button { prepare(.text) } label: { Label("reader.export.text", systemImage: "doc.plaintext") }
            Button { prepare(.json) } label: { Label("reader.export.json", systemImage: "doc.badge.gearshape") }
            Button { prepare(.pdf, share: true) } label: { Label("reader.export.sharePDF", systemImage: "square.and.arrow.up") }
        } label: {
            if busy { ProgressView().controlSize(.small) }
            else { Label("reader.export", systemImage: "square.and.arrow.up") }
        }
        .disabled(busy)
        .fileExporter(isPresented: $exporting, document: file, contentType: file?.type ?? .data,
                      defaultFilename: file?.name) { result in
            if case .failure(let error) = result { store.error = LibraryIssue(error) }
            file = nil
        }
        .sheet(isPresented: $sharePresented, onDismiss: {
            if let url = shareURL { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            shareURL = nil
        }) {
            if let shareURL {
                VStack(spacing: LayoutMetrics.large) {
                    ShareLink(item: shareURL) { Label("reader.export.sharePDF", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent)
                    Button("common.ok") { sharePresented = false }
                }.padding(LayoutMetrics.xLarge)
            }
        }
    }

    private func prepare(_ format: ClipExportFile.Format, share: Bool = false) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let data: Data
                switch format {
                case .pdf: data = try await ClipPDFRenderer.render(note)
                case .html: data = Data(note.htmlDocument.utf8)
                case .text: data = Data(note.plainText.utf8)
                case .json: data = try JSONEncoder().encode(note)
                }
                let file = ClipExportFile(data: data, format: format, title: note.title)
                if share {
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent(file.name).appendingPathExtension("pdf")
                    do { try data.write(to: url, options: .atomic) }
                    catch { try? FileManager.default.removeItem(at: directory); throw error }
                    shareURL = url
                    sharePresented = true
                } else {
                    self.file = file
                    exporting = true
                }
            } catch { store.error = LibraryIssue(error) }
        }
    }
}

private struct ClipExportFile: FileDocument {
    enum Format {
        case pdf, html, text, json
        var type: UTType {
            switch self { case .pdf: .pdf; case .html: .html; case .text: .plainText; case .json: .json }
        }
    }
    static let readableContentTypes: [UTType] = [.pdf, .html, .plainText, .json]
    let data: Data
    let type: UTType
    let name: String
    init(data: Data, format: Format, title: String) {
        self.data = data
        type = format.type
        let reserved = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        let safe = title.components(separatedBy: reserved).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        name = safe.isEmpty ? "Clip" : String(safe.prefix(80))
    }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data; type = configuration.contentType; name = "Clip"
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Render each original independently to avoid the merged sandbox-frame issue.
/// WebKit retains the original layout and vector content in the PDF.
@MainActor private enum ClipPDFRenderer {
    static func render(_ note: Note) async throws -> Data {
        let result = PDFDocument()
        for part in note.parts {
            try Task.checkCancellation()
            let coordinator = PreviewCoordinator()
            let view = previewWebView(coordinator)
            view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            var loaded: Bool?
            coordinator.onLoad = { loaded = $0 }
            coordinator.render(Note.document(for: part), in: view)
            let deadline = Date().addingTimeInterval(15)
            while loaded == nil && Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard loaded == true else { throw CocoaError(.fileReadCorruptFile) }
            let data = try await view.pdf(configuration: WKPDFConfiguration())
            guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
            for index in 0..<pdf.pageCount {
                if let page = pdf.page(at: index) { result.insert(page, at: result.pageCount) }
            }
        }
        guard let data = result.dataRepresentation(), result.pageCount > 0 else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
