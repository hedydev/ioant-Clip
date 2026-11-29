import Foundation
import WebKit

/// Standalone merged HTML, with each archived document isolated and sized to
/// its full rendered content. No live scripts, remote images or extra files.
/// Data-document children can inherit the enclosing document's CSP, so the
/// parent must also explicitly permit embedded data images and fonts.
@MainActor enum ClipHTMLRenderer {
    static func render(_ note: Note) async throws -> String {
        if note.parts.count == 1 { return note.htmlDocument }
        guard !note.parts.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var frames: [String] = []
        for (index, part) in note.parts.enumerated() {
            try Task.checkCancellation()
            let document = Note.document(for: part)
            let coordinator = PreviewCoordinator()
            let view = previewWebView(coordinator)
            view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            var loaded: Bool?
            coordinator.onLoad = { loaded = $0 }
            coordinator.render(document, in: view)
            let deadline = Date().addingTimeInterval(15)
            while loaded == nil && Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard loaded == true else { throw CocoaError(.fileReadCorruptFile) }
            try await Task.sleep(for: .milliseconds(150))
            var size = try await PreviewGeometry.contentSize(of: view)
            guard size.width <= 4096, size.height <= 100000 else { throw CocoaError(.fileWriteOutOfSpace) }
            if size.width > view.bounds.width {
                view.frame.size.width = size.width
                try await Task.sleep(for: .milliseconds(100))
                size = try await PreviewGeometry.contentSize(of: view)
            }
            guard size.width <= 4096, size.height <= 100000 else { throw CocoaError(.fileWriteOutOfSpace) }
            let width = Int(ceil(max(view.bounds.width, size.width)))
            let height = Int(ceil(size.height)) + 8
            let data = Data(document.utf8).base64EncodedString()
            let source = part.sourceURL.map { "<p class=\"source\">\(NotePart.escape($0))</p>" } ?? ""
            frames.append("""
                <section><header>\(index + 1)\(source)</header>
                <iframe sandbox title="Clip \(index + 1)" width="\(width)" height="\(height)" src="data:text/html;charset=utf-8;base64,\(data)"></iframe></section>
                """)
        }
        let title = NotePart.escape(note.title)
        let body = frames.joined(separator: "\n")
        return """
            <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src data:; img-src data:; font-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"><title>\(title)</title>
            <style>html{color-scheme:light dark}body{font-family:system-ui,sans-serif;margin:16px;color:CanvasText;background:Canvas}h1{font-size:24px;overflow-wrap:anywhere}section{margin:0 0 16px}header{font-size:13px;color:GrayText;overflow-wrap:anywhere;margin:4px 0}p.source{margin:4px 0}iframe{display:block;border:0;outline:1px solid #8883;background:Canvas;max-width:none}</style></head><body><h1>\(title)</h1>\(body)</body></html>
            """
    }
}
