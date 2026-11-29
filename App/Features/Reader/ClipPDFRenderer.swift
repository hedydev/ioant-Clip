import Foundation
import WebKit
import PDFKit

/// Each fragment is rendered independently; capture explicit document slices
/// rather than relying on the current viewport or a sandboxed merged iframe.
@MainActor enum ClipPDFRenderer {
    static let maximumPages = 120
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
            // Give embedded local images a bounded opportunity to finish layout.
            try await Task.sleep(for: .milliseconds(150))
            var size = try await PreviewGeometry.contentSize(of: view)
            guard size.width <= 4096, size.height <= 100000 else { throw CocoaError(.fileWriteOutOfSpace) }
            if size.width > view.bounds.width {
                view.frame.size.width = size.width
                try await Task.sleep(for: .milliseconds(100))
                size = try await PreviewGeometry.contentSize(of: view)
            }
            guard size.width <= 4096, size.height <= 100000 else { throw CocoaError(.fileWriteOutOfSpace) }
            let width = max(view.bounds.width, size.width)
            let pageHeight = ceil(width * 297 / 210)
            let count = Int(ceil(size.height / pageHeight))
            guard count > 0, count <= maximumPages - result.pageCount else {
                throw CocoaError(.fileWriteOutOfSpace)
            }
            for index in 0..<count {
                try Task.checkCancellation()
                let y = CGFloat(index) * pageHeight
                let config = WKPDFConfiguration()
                config.rect = CGRect(x: 0, y: y, width: width, height: min(pageHeight, size.height - y))
                let data = try await view.pdf(configuration: config)
                guard let pdf = PDFDocument(data: data), pdf.pageCount == 1,
                      let page = pdf.page(at: 0) else { throw CocoaError(.fileReadCorruptFile) }
                result.insert(page, at: result.pageCount)
            }
        }
        guard result.pageCount > 0, let data = result.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
