import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// A bounded PNG rendering of the actual offline WebKit PDF output.
/// Keep every page in order; never silently crop oversized content.
enum ClipImageRenderer {
    enum ExportError: Error { case tooLarge, invalidPDF, encodingFailed }
    static let maxWidth = 1200
    static let maxHeight = 30000
    static let maxPixels = 36_000_000

    @MainActor static func render(_ note: Note) async throws -> Data {
        let pdf = try await ClipPDFRenderer.render(imageNote(note))
        let worker = Task.detached(priority: .userInitiated) { try rasterize(pdf) }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Header fragments are rendered separately, preventing captured styles
    /// from affecting the title/date/source. The persisted note is not edited.
    static func imageNote(_ note: Note) -> Note {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let heading = "<div style='padding:16px 10px;border-bottom:1px solid #aaa5'><h1 style='font-size:24px;margin:0 0 8px'>\(NotePart.escape(note.title))</h1><div style='color:#888;font-size:13px'>\(formatter.string(from: note.createdAt))</div></div>"
        var parts = [NotePart(html: heading)]
        for part in note.parts {
            if let source = part.sourceURL, !source.isEmpty {
                parts.append(NotePart(html: "<div style='font-size:12px;color:#888;padding:4px 10px'>\(NotePart.escape(source))</div>"))
            }
            parts.append(part)
        }
        var copy = note
        copy.parts = parts
        return copy
    }

    static func rasterize(_ bytes: Data) throws -> Data {
        guard let provider = CGDataProvider(data: bytes as CFData),
              let pdf = CGPDFDocument(provider), pdf.numberOfPages > 0 else { throw ExportError.invalidPDF }
        let pages = try (1...pdf.numberOfPages).map { index -> CGPDFPage in
            guard let page = pdf.page(at: index) else { throw ExportError.invalidPDF }
            return page
        }
        let sizes = pages.map { $0.getBoxRect(.mediaBox).standardized.size }
        guard sizes.allSatisfy({ $0.width.isFinite && $0.height.isFinite && $0.width > 0 && $0.height > 0 }),
              let widest = sizes.map(\.width).max() else { throw ExportError.invalidPDF }
        // Fixed common scale preserves relative sizes across all fragments.
        let scale = CGFloat(maxWidth) / widest
        let widths = sizes.map { Int(ceil($0.width * scale)) }
        let heights = sizes.map { ceil($0.height * scale) }
        let total = heights.reduce(0, +)
        guard total.isFinite, total > 0, total <= CGFloat(maxHeight),
              total * CGFloat(maxWidth) <= CGFloat(maxPixels) else { throw ExportError.tooLarge }
        let height = Int(total)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: maxWidth, height: height,
                                      bitsPerComponent: 8, bytesPerRow: maxWidth * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ExportError.tooLarge }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: maxWidth, height: height))
        var top = CGFloat(height)
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            let h = heights[index]
            let w = CGFloat(widths[index])
            top -= h
            let rect = CGRect(x: (CGFloat(maxWidth) - w) / 2, y: top, width: w, height: h)
            context.saveGState()
            context.clip(to: rect)
            context.concatenate(page.getDrawingTransform(.mediaBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            context.restoreGState()
        }
        guard let image = context.makeImage() else { throw ExportError.encodingFailed }
        let output = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { throw ExportError.encodingFailed }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw ExportError.encodingFailed }
        return output as Data
    }
}
