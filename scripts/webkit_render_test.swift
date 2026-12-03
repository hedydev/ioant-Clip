import AppKit
import WebKit
import ImageIO
import PDFKit
import Foundation

@main struct RenderTest {
    @MainActor static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let first = NotePart(html: "<div style='width:100%;height:170px;background:rgb(230,40,60);color:white'><h1>Rich fixture</h1><table><tr><td>table</td></tr></table><pre>code</pre></div>", text: "Rich fixture table code")
        let second = NotePart(html: "<div style='width:100%;height:150px;background:rgb(35,180,75);color:black'>Second fixture</div>", text: "Second fixture")
        let single = Note(title: "single", parts: [first])
        let merged = Note(title: "merged", parts: [first,second])
        do {
            if ProcessInfo.processInfo.environment["CLIP_READER_SCALE"] == "1" {
                try await verifyReaderScale()
                return
            }
            try await verify(single, red: true, green: false)
            try await verify(merged, red: true, green: true)
            try await verifyThumbnails()
            try await verifyFullPDF()
            try await verifyLongPNG()
            try await verifyMergedHTMLExport()
            try await verifyReaderCursor()
            try await verifyLongNativeScroll()
            print("WebKit real snapshot: single and merged rich content visible")
        } catch {
            fputs("WebKit render regression: \(error)\n", stderr)
            exit(1)
        }
    }
    /// Opt-in diagnostic. Synthetic offline HTML, no daily database or
    /// remote resource requests. Navigation and first visible snapshot are
    /// measured separately; these are not scrolling FPS or process RSS.
    @MainActor static func verifyReaderScale() async throws {
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='200' height='100'><rect width='200' height='100' fill='#e6283c'/></svg>"
        let image = "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
        func elapsed(_ start: ContinuousClock.Instant) -> Double {
            let duration = start.duration(to: .now).components
            return Double(duration.seconds)*1000 + Double(duration.attoseconds)/1e15
        }
        for count in [100,500,2000] {
            let fragment = "<article><h3>Generated article</h3><a data-source-href='/page'>Read more</a><img width='200' height='100' src='\(image)'><p>\(String(repeating:"Offline reader content. ",count:40))</p></article>"
            let part = NotePart(html:String(repeating:fragment,count:count),sourceURL:"https://example.com/")
            let note = Note(title:"Synthetic reader scale",parts:[part])
            var preparation: [Double] = [], extraction: [Double] = [], linkTimes: [Double] = []
            var document = ""
            for _ in 0..<5 {
                var start = ContinuousClock.now
                document = Note.document(for:part)
                preparation.append(elapsed(start))
                start = .now
                let media = note.media
                extraction.append(elapsed(start))
                guard media.count == 1, media.first?.kind == .svg else { throw TestError.thumbnailFailed }
                start = .now
                let links = note.links
                linkTimes.append(elapsed(start))
                guard links.count == count else { throw TestError.htmlIncomplete }
            }
            func median(_ values:[Double]) -> Double { values.sorted()[values.count/2] }
            print(String(format:"READER_SCALE blocks=%d bytes=%d prepare_p50=%.2fms media_p50=%.2fms links_p50=%.2fms",count,document.utf8.count,median(preparation),median(extraction),median(linkTimes)))
            let coordinator = PreviewCoordinator()
            let view = previewWebView(coordinator)
            let size = CGSize(width:680,height:850)
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.frame = NSRect(origin:.zero,size:size)
            defer { view.stopLoading(); window.contentView = nil; window.close() }
            var loaded: Bool?
            var firstDisplayMs: Double?
            let navigationStart = ContinuousClock.now
            coordinator.onLoad = { loaded = $0 }
            coordinator.onFirstDisplay = { firstDisplayMs = elapsed(navigationStart) }
            coordinator.render(document,in:view)
            let deadline = Date().addingTimeInterval(30)
            while (loaded == nil || firstDisplayMs == nil) && Date() < deadline { try await Task.sleep(for:.milliseconds(20)) }
            guard loaded == true, let firstDisplayMs else { throw TestError.navigationFailed }
            print(String(format:"READER_FIRST_DISPLAY blocks=%d elapsed=%.2fms",count,firstDisplayMs))
            let navMs = elapsed(navigationStart)
            let geometry = try await PreviewGeometry.contentSize(of:view)
            let snapshotStart = ContinuousClock.now
            let snapshot = try await view.takeSnapshot(configuration:nil)
            guard let bytes = snapshot.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data:bytes) else { throw TestError.noBitmap }
            var red = 0
            for y in stride(from:0,to:bitmap.pixelsHigh,by:8) {
                for x in stride(from:0,to:bitmap.pixelsWide,by:8) {
                    if let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB),
                       color.redComponent > 0.65 && color.greenComponent < 0.35 && color.blueComponent < 0.4 { red += 1 }
                }
            }
            guard red > 20 else { throw TestError.pixelsMissing(note.title,red,0) }
            print(String(format:"READER_SCALE blocks=%d navigation=%.2fms snapshot_and_pixel_check=%.2fms content_height=%.0f",count,navMs,elapsed(snapshotStart),Double(geometry.height)))
        }
    }

    enum TestError: Error { case pixelsMissing(String,Int,Int), noBitmap, navigationTimeout, navigationFailed, thumbnailFailed, pdfIncomplete, pngIncomplete, htmlIncomplete, cursorHidden }
    @MainActor static func verify(_ note: Note, red: Bool, green: Bool, html: String? = nil, size: CGSize = CGSize(width: 680, height: 850)) async throws {
        let coordinator = PreviewCoordinator()
        let view = previewWebView(coordinator)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        defer { window.contentView = nil; window.close() }
        // Wait for actual navigation completion, then bound compositor readiness.
        // Do not pass a test based on DOM or retry the entire fixture blindly.
        let observer = RenderNavigationObserver(policy: coordinator)
        view.navigationDelegate = observer
        coordinator.render(html ?? note.htmlDocument, in: view)
        let navigationDeadline = Date().addingTimeInterval(15)
        while !observer.finished && !observer.failed && Date() < navigationDeadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard !observer.failed else { throw TestError.navigationFailed }
        guard observer.finished else { throw TestError.navigationTimeout }
        view.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(10)
        var reds = 0, greens = 0
        var attempts = 0
        repeat {
            try await Task.sleep(for: .milliseconds(500))
            let snapshot = try await view.takeSnapshot(configuration: nil)
            guard let data = snapshot.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else { throw TestError.noBitmap }
            reds = 0; greens = 0; attempts += 1
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                    guard let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.65 && color.greenComponent < 0.35 && color.blueComponent < 0.4 { reds += 1 }
                    if color.redComponent < 0.35 && color.greenComponent > 0.5 && color.blueComponent < 0.5 { greens += 1 }
                }
            }
            print("WebKit fixture \(note.title) snapshot \(attempts): red=\(reds) green=\(greens)")
            if (!red || reds >= 20) && (!green || greens >= 20) { return }
            // Nonblank partial rendering is still a failure unless the expected
            // colors arrive before the compositor deadline.
        } while Date() < deadline
        throw TestError.pixelsMissing(note.title, reds, greens)
    }
    @MainActor static func verifyFullPDF() async throws {
        // PDFKit may insert layout whitespace around glyphs. Compare exact
        // non-whitespace characters, in their expected page order, and
        // independently check an embedded SVG's actual rendered pixels.
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='180' height='120' viewBox='0 0 180 120'><rect width='180' height='120' fill='#e02030'/></svg>"
        let image = "<img src='data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())'>"
        let first = NotePart(html: "<p>Clip head fixture</p><div style='height:2700px;background:#ddd'></div><p>Clip tail fixture</p>" + image)
        let second = NotePart(html: "<h2>Clip second fixture</h2>")
        let note = Note(title: "PDF fixture", parts: [first, second])
        let data = try await ClipPDFRenderer.render(note)
        guard let pdf = PDFDocument(data: data) else { throw TestError.pdfIncomplete }
        print("PDF fixture: bytes=\(data.count), pages=\(pdf.pageCount)")
        var head: Int?, tail: Int?, secondPage: Int?
        var artworkPage: Int?
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i) else { throw TestError.pdfIncomplete }
            let raw = page.string ?? ""
            let text = raw.filter { !$0.isWhitespace }
            let bounds = page.bounds(for: .mediaBox)
            print("PDF fixture page \(i + 1): \(bounds.width)x\(bounds.height) extracted=\(String(reflecting: raw))")
            if text.contains("Clipheadfixture") { head = i }
            if text.contains("Cliptailfixture") { tail = i }
            if text.contains("Clipsecondfixture") { secondPage = i }
            let thumbnail = page.thumbnail(of: NSSize(width: 400, height: 400), for: .mediaBox)
            if let bytes = thumbnail.tiffRepresentation, let bitmap = NSBitmapImageRep(data: bytes) {
                var reds = 0
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                        if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                           color.redComponent > 0.65 && color.greenComponent < 0.35 && color.blueComponent < 0.35 {
                            reds += 1
                        }
                    }
                }
                if reds >= 20 { artworkPage = i }
                print("PDF fixture page \(i + 1): red artwork samples=\(reds)")
            }
        }
        guard pdf.pageCount >= 4, let head, let tail, let secondPage, let artworkPage,
              head == 0, tail > head, secondPage == pdf.pageCount - 1,
              tail < secondPage, artworkPage >= tail, artworkPage < secondPage else {
            throw TestError.pdfIncomplete
        }
        print("PDF export: \(pdf.pageCount) pages, ordered first/last/merged text and embedded SVG pixels preserved")
    }

    @MainActor static func verifyLongPNG() async throws {
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='180' height='120'><rect width='180' height='120' fill='#e02030'/></svg>"
        let image = "<img src='data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())'>"
        let a = NotePart(html: "<div style='height:100px;background:#2040e0'></div><div style='height:2700px;background:#ddd'></div>" + image, sourceURL: "https://example.com/first")
        let b = NotePart(html: "<div style='height:160px;background:#20b030'>Second</div>")
        let note = Note(title: "PNG & <fixture>", parts: [a,b])
        let prepared = ClipImageRenderer.imageNote(note)
        guard prepared.parts.count == 4, prepared.parts[0].html?.contains("PNG &amp; &lt;fixture&gt;") == true,
              prepared.parts[1].html?.contains("https://example.com/first") == true,
              prepared.parts[2] == a, prepared.parts[3] == b else { throw TestError.pngIncomplete }
        let bytes = try await ClipImageRenderer.render(note)
        guard let bitmap = NSBitmapImageRep(data: bytes), bitmap.pixelsWide == 1200,
              bitmap.pixelsHigh > 3600 else { throw TestError.pngIncomplete }
        var blue = 0, red = 0, green = 0
        var firstBlue: Int?, firstRed: Int?, firstGreen: Int?
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                guard let color = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.blueComponent > 0.65 && color.redComponent < 0.35 && color.greenComponent < 0.4 {
                    blue += 1; if firstBlue == nil { firstBlue = y }
                }
                if color.redComponent > 0.65 && color.greenComponent < 0.35 && color.blueComponent < 0.35 {
                    red += 1; if firstRed == nil { firstRed = y }
                }
                if color.greenComponent > 0.5 && color.redComponent < 0.35 && color.blueComponent < 0.35 {
                    green += 1; if firstGreen == nil { firstGreen = y }
                }
            }
        }
        print("PNG fixture: \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) bytes=\(bytes.count), head blue=\(blue), tail SVG red=\(red), second green=\(green), positions=\(String(describing:firstBlue)),\(String(describing:firstRed)),\(String(describing:firstGreen))")
        guard blue > 20, red > 20, green > 20, let firstBlue, let firstRed, let firstGreen,
              firstBlue < firstRed, firstRed < firstGreen else { throw TestError.pngIncomplete }
    }

    @MainActor static func verifyMergedHTMLExport() async throws {
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='200' height='140'><rect width='200' height='140' fill='#e6283c'/></svg>"
        let image = "<img src='data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())'>"
        let first = NotePart(html: "<div style='height:430px;background:#eee'></div>" + image, sourceURL: "https://example.com/a")
        let second = NotePart(html: "<div style='height:120px;background:#23b44b'>Second</div>")
        let note = Note(title: "Merged & <fixture>", parts: [first, second])
        let html = try await ClipHTMLRenderer.render(note)
        guard html.contains("Merged &amp; &lt;fixture&gt;"),
              html.components(separatedBy: "<iframe sandbox").count == 3,
              html.contains("https://example.com/a"),
              html.contains("default-src 'none'"), !html.contains("allow-scripts") else { throw TestError.htmlIncomplete }
        // Snapshot the standalone document, not the independent source views.
        // The red SVG is below the first fragment's initial viewport content;
        // the green fragment must remain visible after the first full block.
        try await verify(note, red: true, green: true, html: html, size: CGSize(width: 960, height: 1100))
        print("Merged HTML export: independent offline frames, embedded artwork and subsequent block visible")
    }

    @MainActor static func verifyLongNativeScroll() async throws {
        let coordinator = PreviewCoordinator()
        let view = previewWebView(coordinator)
        let size = CGSize(width:680,height:500)
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(origin:.zero,size:size)
        defer { view.stopLoading(); window.contentView = nil; window.close() }
        let part = NotePart(html:"<div style='height:125000px'>Head</div><p id='tail'>Tail</p>")
        var loaded: Bool?
        coordinator.onLoad = { loaded = $0 }
        coordinator.render(Note.document(for:part),in:view)
        let deadline = Date().addingTimeInterval(15)
        while loaded == nil && Date() < deadline { try await Task.sleep(for:.milliseconds(50)) }
        guard loaded == true, let native = view as? LayoutAwarePreviewWebView,
              !native.forwardVerticalWheel else { throw TestError.navigationFailed }
        let geometry = try await PreviewGeometry.contentSize(of:view)
        guard geometry.height > 100000 else { throw TestError.htmlIncomplete }
        let _: Any = try await withCheckedThrowingContinuation { continuation in
            view.evaluateJavaScript("window.scrollTo(0,document.body.scrollHeight); window.scrollY",in:nil,in:.defaultClient) { result in continuation.resume(with:result) }
        }
        let value: Any = try await withCheckedThrowingContinuation { continuation in
            view.evaluateJavaScript("[window.scrollY,document.getElementById('tail').getBoundingClientRect().bottom,window.innerHeight]",in:nil,in:.defaultClient) { result in continuation.resume(with:result) }
        }
        guard let values = value as? [NSNumber], values.count == 3,
              values[0].doubleValue > 100000,
              values[1].doubleValue > 0,
              values[1].doubleValue <= values[2].doubleValue else { throw TestError.htmlIncomplete }
        print("Native reader scroll: tail visible beyond 100000px; standalone view has no wheel forwarding")
    }

    @MainActor static func verifyReaderCursor() async throws {
        let html = "<div id='player' style='cursor:none'><img id='poster' style='cursor:none' alt='Poster'><a id='link' data-source-href='/watch' style='cursor:none'><span id='label' style='cursor:none'>Link</span></a></div>"
        let part = NotePart(html: html, sourceURL: "https://example.com/")
        let coordinator = PreviewCoordinator()
        let view = previewWebView(coordinator)
        view.frame = CGRect(x: 0, y: 0, width: 680, height: 320)
        var loaded: Bool?
        coordinator.onLoad = { loaded = $0 }
        coordinator.render(Note.document(for: part), in: view)
        let deadline = Date().addingTimeInterval(15)
        while loaded == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        guard loaded == true else { throw TestError.navigationTimeout }
        let value: Any = try await withCheckedThrowingContinuation { continuation in
            view.evaluateJavaScript("['player','poster','link','label'].map(id => getComputedStyle(document.getElementById(id)).cursor)",
                                    in: nil, in: .defaultClient) { result in continuation.resume(with: result) }
        }
        guard let cursors = value as? [String], cursors == ["auto","auto","pointer","pointer"] else {
            throw TestError.cursorHidden
        }
        print("Reader cursor: archived hidden player/poster restored, clickable link and child use pointer")
    }

    @MainActor static func verifyThumbnails() async throws {
        guard let graphics = CGContext(data: nil, width: 1600, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw TestError.thumbnailFailed }
        graphics.setFillColor(red: 0, green: 0.8, blue: 0, alpha: 1)
        graphics.fill(CGRect(x: 0, y: 0, width: 1600, height: 800))
        let data = NSMutableData()
        guard let raster = graphics.makeImage(), let encoder = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)
        else { throw TestError.thumbnailFailed }
        CGImageDestinationAddImage(encoder, raster, nil)
        guard CGImageDestinationFinalize(encoder) else { throw TestError.thumbnailFailed }
        let html = "<img src='data:image/png;base64,\(data.base64EncodedString())'>"
        let media = Note(title: "Thumbnail fixture", parts: [NotePart(html: html)]).media
        let store = MediaThumbnailStore()
        guard let item = media.first else { throw TestError.thumbnailFailed }
        let id = UUID()
        guard let thumb = await store.image(for: id, media: item), thumb.width == 320, thumb.height == 160,
              let reused = await store.image(for: id, media: item), reused === thumb
        else { throw TestError.thumbnailFailed }

        // Tiny source icon, matching captured inline SVG geometry. A center
        // pixel alone can pass even when the artwork is unusably small.
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 16 16'><rect width='16' height='16' fill='red'/></svg>"
        let source = "<img src='data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())'>"
        guard let vector = Note(title: "SVG fixture", parts: [NotePart(html: source)]).media.first else {
            throw TestError.thumbnailFailed
        }
        async let first = store.image(for: UUID(), media: vector)
        async let second = store.image(for: UUID(), media: vector)
        let thumbs = await [first, second]
        for image in thumbs {
            guard let image else { throw TestError.thumbnailFailed }
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB),
                  color.redComponent > 0.7, color.greenComponent < 0.35 else { throw TestError.thumbnailFailed }
            var redSamples = 0, samples = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    samples += 1
                    if let sample = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                       sample.redComponent > 0.7 && sample.greenComponent < 0.35 && sample.blueComponent < 0.35 {
                        redSamples += 1
                    }
                }
            }
            // 16x16 native rendering occupies <1% of this canvas; contain
            // sizing should occupy comfortably more than 20%.
            print("SVG thumbnail artwork coverage: \(redSamples)/\(samples)")
            guard redSamples * 5 > samples else { throw TestError.thumbnailFailed }
        }
        // The reader reuses the cache while switching tabs and invalidates
        // it only when its stored fragment sequence changes.
        store.invalidate()
        guard let refreshed = await store.image(for: id, media: item),
              refreshed !== thumb, refreshed.width == thumb.width else { throw TestError.thumbnailFailed }
        let invalidatedID = UUID()
        store.isScrolling = true
        let queued = Task { await store.image(for: invalidatedID, media: vector) }
        try await Task.sleep(for: .milliseconds(300))
        store.invalidate()
        let discarded = await queued.value
        guard discarded == nil, let restored = await store.image(for: invalidatedID, media: vector) else {
            throw TestError.thumbnailFailed
        }
        guard restored.width > 0 else { throw TestError.thumbnailFailed }
        print("Media thumbnails: bounded raster, cache reuse, invalidation, stale work rejection and serial SVG snapshots passed")
    }

}

/// Preserve production navigation policy in the real WebKit fixture.
private final class RenderNavigationObserver: NSObject, WKNavigationDelegate {
    private let policy: PreviewCoordinator
    init(policy: PreviewCoordinator) { self.policy = policy }
    var finished = false
    var failed = false
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        policy.webView(webView, decidePolicyFor: action, decisionHandler: decisionHandler)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed = true }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true }
}
