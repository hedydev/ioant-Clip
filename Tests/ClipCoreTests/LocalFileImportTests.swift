import XCTest
import Foundation
@testable import ClipCore

final class LocalFileImportTests: XCTestCase {
    func testTextHTMLAndCapture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let text = root.appendingPathComponent("hello.txt")
        try Data("hello 中文".utf8).write(to: text)
        guard case .content(let part, let title, false) = try LocalFileImport.prepare(text) else { return XCTFail("text") }
        XCTAssertEqual(part.text, "hello 中文")
        XCTAssertEqual(title, "hello.txt")
        let html = root.appendingPathComponent("page.html")
        try Data("<b>hello</b>".utf8).write(to: html)
        guard case .content(let page, _, _) = try LocalFileImport.prepare(html) else { return XCTFail("HTML") }
        XCTAssertEqual(page.html, "<b>hello</b>")
        let json = root.appendingPathComponent("capture.json")
        try Data(#"{"version":1,"title":"capture","sourceURL":"https://example.com","mode":"page","html":"<p>hello</p>","text":"hello"}"#.utf8).write(to: json)
        guard case .content(let capture, let name, _) = try LocalFileImport.prepare(json) else { return XCTFail("capture") }
        XCTAssertEqual(name, "capture")
        XCTAssertEqual(capture.sourceURL, "https://example.com")
        let invalid = root.appendingPathComponent("no.exe")
        try Data([1,2,3]).write(to: invalid)
        XCTAssertThrowsError(try LocalFileImport.prepare(invalid))
    }

    func testAudioVideoReferenceRoundTripAndLegacy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ClipAssetStore(root: root.appendingPathComponent("assets"))
        for (name, expected) in [("sample.wav", MediaFileReference.Kind.audio), ("sample.mov", .movie)] {
            let source = root.appendingPathComponent(name)
            let bytes = Data(repeating: 42, count: 700_000)
            try bytes.write(to: source)
            guard case .media(let part, let title) = try LocalFileImport.prepare(source) else { return XCTFail("media") }
            XCTAssertEqual(title, name)
            XCTAssertEqual(part.mediaFile?.kind, expected)
            let staged = try StoredClipPart(part: part, store: store, resolvedMediaFile: source)
            let decoded = try JSONDecoder().decode(StoredClipPart.self, from: JSONEncoder().encode(staged))
            let restored = try decoded.inlinePart(store: store)
            XCTAssertEqual(restored.mediaFile?.filename, name)
            XCTAssertEqual(restored.mediaFile?.kind, expected)
            XCTAssertEqual(try store.data(for: XCTUnwrap(restored.mediaFile?.asset)), bytes)
            XCTAssertEqual(Note(title: name, parts: [restored]).media.first?.kind, expected == .audio ? .audio : .video)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
        }
        let source = root.appendingPathComponent("legacy.mp4")
        try Data([1,2,3]).write(to: source)
        let legacy = NotePart(mediaFile: .init(id: UUID(), kind: .movie, byteCount: 3))
        let stored = try StoredClipPart(part: legacy, store: store, resolvedMediaFile: source)
        XCTAssertNil(stored.mediaKind)
        XCTAssertEqual(try stored.inlinePart(store: store).mediaFile?.kind, .movie)
        XCTAssertFalse(MediaFileReference.validFilename("../evil.wav"))
        XCTAssertFalse(MediaFileReference.validFilename("bad\\name"))
    }
}
