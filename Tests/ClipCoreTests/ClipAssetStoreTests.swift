import Foundation
import XCTest
@testable import ClipCore

final class ClipAssetStoreTests: XCTestCase {
    func testIdenticalPayloadsSharePhysicalFileAndRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipAssetStore(root: directory.appendingPathComponent("assets"))
        let bytes = Data(repeating: 42, count: 900_000)
        let a = try store.put(bytes)
        let b = try store.put(bytes)
        let source = directory.appendingPathComponent("input")
        try bytes.write(to: source)
        let c = try store.putFile(source, maxBytes: 900_000)
        XCTAssertEqual(a, b)
        XCTAssertEqual(b, c)
        XCTAssertEqual(try store.file(for: a), try store.file(for: c))
        XCTAssertEqual(try store.data(for: a), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.file(for: a).deletingLastPathComponent().path).count, 1)
        XCTAssertThrowsError(try store.putFile(source, maxBytes: 899_999))
        XCTAssertThrowsError(try store.put(bytes, maxBytes: 899_999))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let other = try store.put(Data(repeating: 43, count: bytes.count))
        XCTAssertNotEqual(a, other)
        let empty = try store.put(Data())
        XCTAssertEqual(try store.data(for: empty), Data())
    }

    func testCorruptionAndUnsafeReferencesAreRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ClipAssetStore(root: root)
        let bytes = Data([1,2,3])
        let ref = try store.put(bytes)
        let file = try store.file(for: ref)
        try Data([3,2,1]).write(to: file)
        XCTAssertThrowsError(try store.data(for: ref))
        XCTAssertThrowsError(try store.put(bytes))
        XCTAssertThrowsError(try store.file(for: .init(sha256: "../" + String(repeating: "a", count: 61), byteCount: 3)))
    }

    func testLargeEmbeddedMediaDeduplicatesAcrossDifferentDocuments() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try ClipLocalRepository(root:root)
        let binary = Data(repeating:51,count:1_000_000)
        let url = "data:image/png;base64," + binary.base64EncodedString()
        let a = Note(title:"A",parts:[.init(html:"<p>甲🌏</p><img src='\" + url + "'>",text:"甲")])
        let b = Note(title:"B",parts:[.init(html:"<div>乙</div><img src='\" + url + "'><img src='\" + url + "'>",text:"乙")])
        try db.insert(a)
        try db.insert(b)
        XCTAssertEqual(try db.note(a.id),a)
        XCTAssertEqual(try db.note(b.id),b)
        let first = try XCTUnwrap(db.record(a.id)?.parts.first)
        let second = try XCTUnwrap(db.record(b.id)?.parts.first)
        XCTAssertNotNil(first.htmlSegments)
        XCTAssertNotNil(second.htmlSegments)
        let shared = first.assets.intersection(second.assets)
        XCTAssertEqual(shared.count,1)
        XCTAssertEqual(shared.first?.byteCount,Int64(binary.count))
        XCTAssertLessThan(try db.usage().referencedBytes,Int64(binary.count + 1024))
        try db.delete([a.id])
        XCTAssertEqual(try db.note(b.id),b)
    }

    func testSegmentsPreserveNoncanonicalAndSmallDataURLs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ClipAssetStore(root:root)
        let data = Data(repeating:42,count:6000)
        let good = "data:video/mp4;base64," + data.base64EncodedString()
        let raw = "<p>data:image/png;base64,AB== data:image/svg+xml,%3Csvg%3E</p><video src='\" + good + "'></video>"
        let part = NotePart(html:raw,text:"Unicode 🎵")
        let envelope = try StoredClipPart(part:part,store:store)
        XCTAssertNotNil(envelope.htmlSegments)
        XCTAssertEqual(try envelope.inlinePart(store:store),part)
        let tiny = NotePart(html:"<img src='data:image/png;base64,AQID'>")
        XCTAssertNil(try StoredClipPart(part:tiny,store:store).htmlSegments)
    }

    func testPartEnvelopeDeduplicatesAndPreservesOriginalBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ClipAssetStore(root: root)
        let part = NotePart(html: "<p>原文🌏</p>", text: "文字", image: Data([1,2,3]),
                            imageMIME: "image/png", sourceURL: "https://example.com/", captureMode: "selection")
        let first = try StoredClipPart(part: part, store: store)
        let second = try StoredClipPart(part: part, store: store)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.assets.count, 3)
        let decoded = try JSONDecoder().decode(StoredClipPart.self, from: JSONEncoder().encode(first))
        XCTAssertEqual(try decoded.inlinePart(store: store), part)
        let blank = NotePart(html: "", text: "")
        XCTAssertEqual(try StoredClipPart(part: blank, store: store).inlinePart(store: store), blank)
    }
}
