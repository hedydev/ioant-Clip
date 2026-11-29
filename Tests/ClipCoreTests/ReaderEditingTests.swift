import XCTest
@testable import ClipCore

final class ReaderEditingTests: XCTestCase {
    func testRestoredArchivedLinks() {
        let html = "<a data-source-href='/docs?a=1&amp;b=2'>Docs</a><a href='javascript:alert(1)'>Bad</a><!-- <a data-source-href='/hidden'> -->"
        let rendered = Note.document(for: NotePart(html: html, sourceURL: "https://example.com/page"))
        XCTAssertTrue(rendered.contains("href=\"https://example.com/docs?a=1&amp;b=2\""))
        XCTAssertTrue(rendered.contains("target=\"_self\""))
        XCTAssertTrue(rendered.contains("default-src 'none'"))
        XCTAssertFalse(rendered.contains("https://example.com/hidden"))
    }

    func testInsertAndRemoveWithStaleSnapshotProtection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let a = Note(title: "A", tags: ["One"], parts: [.init(text: "first"), .init(text: "last")])
        let b = Note(title: "B", tags: ["Two"], parts: [.init(image: Data([1,2]), imageMIME: "image/png")])
        try NoteLibrary(notes: [a,b]).save(to: url)
        let db = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertFalse(try db.insertParts(from: a.id, into: a.id, at: 0, expected: a.parts).value)
        XCTAssertTrue(try db.insertParts(from: b.id, into: a.id, at: 1, expected: a.parts).value)
        let updated = try XCTUnwrap(db.note(a.id))
        XCTAssertEqual(updated.parts, [a.parts[0], b.parts[0], a.parts[1]])
        XCTAssertEqual(updated.tags, ["One","Two"])
        XCTAssertEqual(updated.title, a.title)
        XCTAssertEqual(try db.note(b.id), b)
        XCTAssertFalse(try db.removePart(from: a.id, at: 0, expected: a.parts).value)
        XCTAssertTrue(try db.removePart(from: a.id, at: 1, expected: updated.parts).value)
        XCTAssertEqual(try db.note(a.id)?.parts, a.parts)
        XCTAssertFalse(try db.removePart(from: b.id, at: 0, expected: b.parts).value)
        XCTAssertEqual(try db.count(), 2)
    }
}
