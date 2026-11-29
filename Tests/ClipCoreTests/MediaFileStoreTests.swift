import Foundation
import XCTest
@testable import ClipCore

final class MediaFileStoreTests: XCTestCase {
    func testStreamingRoundTripAndImmutableIdentity() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.mp4")
        let bytes = Data(repeating: 42, count: 700_000)
        try bytes.write(to: source)
        let store = MediaFileStore(root: dir.appendingPathComponent("media"))
        let ref = try store.importMovie(from: source, maxBytes: 700_000)
        let decoded = try JSONDecoder().decode(MediaFileStore.Reference.self, from: JSONEncoder().encode(ref))
        XCTAssertEqual(ref, decoded)
        XCTAssertEqual(try Data(contentsOf: store.file(for: decoded)), bytes)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertNotEqual(try store.importMovie(from: source, maxBytes: 700_000).id, ref.id)
        try Data([1]).write(to: store.file(for: ref))
        XCTAssertThrowsError(try store.file(for: ref))
    }

    func testRejectedSourcesDoNotPublishFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.mp4")
        let root = dir.appendingPathComponent("media")
        let store = MediaFileStore(root: root)
        try Data().write(to: source)
        XCTAssertThrowsError(try store.importMovie(from: source, maxBytes: 100))
        try Data(repeating: 1, count: 101).write(to: source)
        XCTAssertThrowsError(try store.importMovie(from: source, maxBytes: 100))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        let link = dir.appendingPathComponent("link.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try store.importMovie(from: link, maxBytes: 1000))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
}
