import SwiftUI
import UniformTypeIdentifiers
import WebKit
import PDFKit

struct ClipExportMenu: View {
    @EnvironmentObject private var store: LocalLibraryStore
    @Environment(\.clipTheme) private var theme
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
            Button { prepare(.png) } label: { Label("reader.export.image", systemImage: "photo") }
            Button { prepare(.pdf, share: true) } label: { Label("reader.export.sharePDF", systemImage: "square.and.arrow.up") }
        } label: {
            if busy { ProgressView().controlSize(.small) }
            else { Label("reader.export", systemImage: "square.and.arrow.up").foregroundStyle(theme.action) }
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #endif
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
                case .html: data = Data(try await ClipHTMLRenderer.render(note).utf8)
                case .png: data = try await ClipImageRenderer.render(note)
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
            } catch ClipImageRenderer.ExportError.tooLarge {
                store.error = LibraryIssue("reader.export.imageTooLarge")
            } catch { store.error = LibraryIssue(error) }
        }
    }
}

private struct ClipExportFile: FileDocument {
    enum Format {
        case pdf, html, png
        var type: UTType {
            switch self { case .pdf: .pdf; case .html: .html; case .png: .png }
        }
    }
    static let readableContentTypes: [UTType] = [.pdf, .html, .png]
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

