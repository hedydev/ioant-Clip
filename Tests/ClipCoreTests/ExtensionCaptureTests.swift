import XCTest
@testable import ClipCore

final class ExtensionCaptureTests: XCTestCase {
    func testSafariPingAndQueueImport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("CaptureInbox")
        let ping = SafariCaptureBridge.respond(["version":1,"action":"ping"], inbox: inbox, evidenceDirectory: root, language: "zh-Hans")
        XCTAssertEqual(ping["state"] as? String, "reachable")
        XCTAssertEqual(ping["language"] as? String, "zh-Hans")
        XCTAssertEqual(ping["captureReady"] as? Bool,true)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:inbox.path).isEmpty)
        XCTAssertEqual(SharedExtensionEvidence.read(.safari, directory: root)?.activity, .ping)
        let bad = SafariCaptureBridge.respond(["version":1,"action":"capture","capture":["version":2]], inbox: inbox, evidenceDirectory: root, language: nil)
        XCTAssertEqual(bad["ok"] as? Bool, false)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:inbox.path).isEmpty)
        let payload: [String: Any] = ["version":1,"title":"Synthetic Safari","sourceURL":"https://example.com/","mode":"selection","html":"<b>Example</b>","text":"Example"]
        let reply = SafariCaptureBridge.respond(["version":1,"action":"capture","capture":payload], inbox: inbox, evidenceDirectory: root, language: nil)
        XCTAssertEqual(reply["state"] as? String, "queued")
        let id = try XCTUnwrap(UUID(uuidString: try XCTUnwrap(reply["id"] as? String)))
        XCTAssertEqual(SharedExtensionEvidence.read(.safari, directory: root)?.activity, .queued)
        var library = NoteLibrary()
        let url = root.appendingPathComponent("notes.json")
        XCTAssertEqual(try CaptureInbox.drain(directory: inbox, libraryURL: url, library: &library).imported,[id])
        XCTAssertEqual(try NoteLibrary.load(from: url),library)
        XCTAssertEqual(library.notes.first?.parts.first?.html,"<b>Example</b>")
        XCTAssertNil(library.syncEnrollment)
    }
    func testSafariReadinessRequiresActualInboxAccessNotAppLaunchOrEvidence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let inbox = root.appendingPathComponent("CaptureInbox")
        let request = ["version":1,"action":"ping"] as [String:Any]
        XCTAssertEqual(SafariCaptureBridge.respond(request,inbox:nil,evidenceDirectory:root,language:nil)["ok"] as? Bool,false)
        let blocked = root.appendingPathComponent("not-a-directory")
        try Data().write(to:blocked)
        XCTAssertEqual(SafariCaptureBridge.respond(request,inbox:blocked,evidenceDirectory:root,language:nil)["ok"] as? Bool,false)
        let ready = SafariCaptureBridge.respond(request,inbox:inbox,evidenceDirectory:blocked,language:nil)
        XCTAssertEqual(ready["captureReady"] as? Bool,true)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:inbox.path).isEmpty)
    }

    func testSharedTextURLAndImage() throws {
        var composer = ShareCaptureComposer()
        try composer.addText("Example <script>")
        try composer.addText("Example <script>")
        try composer.addURL(URL(string: "https://example.com/")!)
        try composer.addURL(URL(string: "https://example.com/")!)
        let png = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR2QAAAAASUVORK5CYII=")!
        try composer.addPNG(png)
        let value = try WebCapture.decode(composer.envelope())
        XCTAssertEqual(value.text,"Example <script>\nhttps://example.com/")
        XCTAssertEqual(value.sourceURL,"https://example.com/")
        XCTAssertTrue(value.html.contains("&lt;script&gt;"))
        XCTAssertTrue(value.html.contains(png.base64EncodedString()))
        XCTAssertThrowsError(try composer.addPNG(png))
        XCTAssertThrowsError(try composer.addURL(URL(fileURLWithPath:"/example")))
    }
    func testURLShareCandidate() throws {
        let link = URL(string: "https://example.com/article")!
        var chrome = ShareCaptureComposer()
        try chrome.addText("Article title")
        try chrome.addURL(link)
        XCTAssertEqual(chrome.pageCandidate, link)
        var text = ShareCaptureComposer()
        try text.addText(link.absoluteString)
        XCTAssertEqual(text.pageCandidate, link)
        var plain = ShareCaptureComposer()
        try plain.addText("See https://example.com/article")
        XCTAssertNil(plain.pageCandidate)
        try chrome.addURL(URL(string:"https://example.org")!)
        XCTAssertNil(chrome.pageCandidate)
    }
    func testSafariShareUsesTheRenderedPageEnvelope() throws {
        let capture = WebCapture(version: 1, title: "Example", sourceURL: "https://example.com/", mode: "page",
                                 html: "<main><h1>Example article</h1></main>", text: "Example article", truncated: false)
        let payload = String(decoding: try JSONEncoder().encode(capture), as: UTF8.self)
        let envelope = try ShareCaptureComposer.webPageEnvelope(["capture": payload])
        XCTAssertEqual(try WebCapture.decode(envelope), capture)
        XCTAssertThrowsError(try ShareCaptureComposer.webPageEnvelope(["error": "error_empty"]))
        XCTAssertThrowsError(try ShareCaptureComposer.webPageEnvelope(["capture": payload.replacingOccurrences(of: "https:", with: "file:")]))
    }

    func testShareQueueAndEvidence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var composer = ShareCaptureComposer()
        XCTAssertThrowsError(try composer.envelope())
        try composer.addText("Synthetic share")
        let inbox = root.appendingPathComponent("CaptureInbox")
        let id = try SharedCaptureInbox.enqueue(composer.envelope(),directory:inbox)
        XCTAssertThrowsError(try SharedExtensionEvidence.record(.share,activity:.ping,directory:root))
        try SharedExtensionEvidence.record(.share,activity:.queued,directory:root)
        XCTAssertEqual(SharedExtensionEvidence.read(.share,directory:root)?.activity,.queued)
        XCTAssertNil(SharedExtensionEvidence.read(.safari,directory:root))
        var library = NoteLibrary()
        let url = root.appendingPathComponent("notes.json")
        XCTAssertEqual(try CaptureInbox.drain(directory:inbox,libraryURL:url,library:&library).imported,[id])
        XCTAssertEqual(try NoteLibrary.load(from:url),library)
        XCTAssertNil(library.syncEnrollment)
    }
}
