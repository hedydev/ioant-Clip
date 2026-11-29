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
