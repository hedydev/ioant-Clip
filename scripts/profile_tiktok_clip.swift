import AppKit
import WebKit
import Foundation

@main struct ReaderProfile {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let legacy = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/ioant-Note/notes.json")
        let title = "Explore - Find your favorite videos on TikTok"
        let page = try SQLiteNoteRepository.readPage(legacyURL: legacy, query: title, filter: .all, after: nil, limit: 20)
        guard let row = page.rows.first(where: { $0.title == title }) ?? page.rows.first(where: { $0.title.contains(title) }) else {
            print("BLOCKED: target clip not found"); exit(1)
        }
        let clock = ContinuousClock()
        var start = clock.now
        guard let note = try SQLiteNoteRepository.readNote(row.id, legacyURL: legacy) else { exit(1) }
        print("readNote elapsed=\(start.duration(to: clock.now)) parts=\(note.parts.count)"); fflush(stdout)
        for (index,part) in note.parts.enumerated() {
            print("prepare start part=\(index+1)"); fflush(stdout)
            start = clock.now
            let html = Note.document(for: part)
            print("prepare elapsed=\(start.duration(to: clock.now)) bytes=\(html.utf8.count)"); fflush(stdout)
            let coordinator = PreviewCoordinator()
            let view = previewWebView(coordinator)
            let window = NSWindow(contentRect: CGRect(x:0,y:0,width:780,height:320), styleMask:[.borderless], backing:.buffered, defer:false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.frame = CGRect(x:0,y:0,width:780,height:320)
            var loaded: Bool?
            coordinator.onLoad = { loaded = $0 }
            start = clock.now
            coordinator.render(html, in:view)
            print("loadHTMLString returned elapsed=\(start.duration(to:clock.now))"); fflush(stdout)
            let deadline = clock.now.advanced(by: .seconds(45))
            while loaded == nil && clock.now < deadline { try await Task.sleep(for:.milliseconds(100)) }
            print("navigation elapsed=\(start.duration(to:clock.now)) outcome=\(String(describing:loaded))"); fflush(stdout)
            if loaded == true {
                start = clock.now
                let size = try await PreviewGeometry.contentSize(of:view)
                print("geometry elapsed=\(start.duration(to:clock.now)) width=\(size.width) height=\(size.height)"); fflush(stdout)
            }
            view.stopLoading()
            window.contentView = nil
            window.close()
        }
    }
}
