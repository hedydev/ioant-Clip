import XCTest
@testable import ClipCore

final class ReaderEditingTests: XCTestCase {
    func testLargeArchivedHTMLRestoresLinksWithoutChangingMediaOrUnicode() {
        let embedded = String(repeating: "ABcd0123", count: 4000)
        let fragment = "<div>中文🙂日本語<img src='data:image/png;base64,\(embedded)'><a data-source-href='/docs?x=1&amp;y=2'>連結</a></div>"
        let html = "<!-- <a data-source-href='/hidden'> -->" + String(repeating: fragment, count: 428) + "<a href='javascript:alert(1)'>bad</a>"
        let clock = ContinuousClock()
        let start = clock.now
        let rewritten = Note.clickableAnchors(in: html, relativeTo: "https://example.com/")
        print("Large HTML rewrite: \(html.utf8.count) bytes, \(start.duration(to: clock.now))")
        XCTAssertEqual(rewritten.components(separatedBy: "href=\"https://example.com/docs?x=1&amp;y=2\"").count - 1, 428)
        XCTAssertEqual(rewritten.components(separatedBy: embedded).count - 1, 428)
        XCTAssertEqual(rewritten.components(separatedBy: "中文🙂日本語").count - 1, 428)
        XCTAssertTrue(rewritten.hasPrefix("<!-- <a data-source-href='/hidden'> -->"))
        XCTAssertTrue(rewritten.hasSuffix("<a href='javascript:alert(1)'>bad</a>"))
    }

    func testMetadataEditChecksLatestStateAcrossConnections() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let note = Note(title: "Original", tags: ["Old"], parts: [.init(html: String(repeating: "A", count: 2_000_000))])
        try NoteLibrary(notes: [note]).save(to: url)
        let first = try SQLiteNoteRepository(legacyURL: url)
        let second = try SQLiteNoteRepository(legacyURL: url)
        let baseline = SQLiteNoteRepository.EditBaseline(note)
        XCTAssertTrue(try first.appendTag("Concurrent", to: note.id).changed)
        let before = try first.snapshot()
        XCTAssertFalse(try second.editClip(note.id, title: "Stale", tags: [], colors: [:], expected: baseline).value)
        XCTAssertEqual(try first.snapshot(), before)
        let updated = try XCTUnwrap(first.note(note.id))
        XCTAssertTrue(try second.editClip(note.id, title: "New", tags: updated.tags, colors: [:], expected: .init(updated)).changed)
        XCTAssertEqual(try first.note(note.id)?.parts, note.parts)
        XCTAssertEqual(try first.note(note.id)?.tags, ["Old", "Concurrent"])
        XCTAssertEqual(try first.note(note.id)?.title, "New")
    }

    func testMergeRejectsMissingSourceWithoutPartialCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let a = Note(title: "A", parts: [.init(text: "A")])
        let b = Note(title: "B", parts: [.init(text: "B")])
        let c = Note(title: "C", parts: [.init(text: "C")])
        try NoteLibrary(notes: [a,b,c]).save(to: url)
        let writer = try SQLiteNoteRepository(legacyURL: url)
        let other = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertTrue(try other.deleteClips([c.id]).changed)
        let before = try writer.snapshot()
        let missing = try writer.mergeClips([a.id,b.id,c.id])
        XCTAssertNil(missing.value)
        XCTAssertFalse(missing.changed)
        XCTAssertEqual(try writer.snapshot(), before)
        let merged = try XCTUnwrap(writer.mergeClips([a.id,b.id]).value)
        XCTAssertEqual(try other.note(merged)?.parts.count, 2)
        XCTAssertEqual(try other.note(a.id), a)
        XCTAssertEqual(try other.note(b.id), b)
        XCTAssertEqual(try other.count(), 3)
    }

    func testRestoredArchivedLinks() {
        let html = "<a data-source-href='/docs?a=1&amp;b=2'>Docs</a><a href='javascript:alert(1)'>Bad</a><!-- <a data-source-href='/hidden'> -->"
        let rendered = Note.document(for: NotePart(html: html, sourceURL: "https://example.com/page"))
        XCTAssertTrue(rendered.contains("href=\"https://example.com/docs?a=1&amp;b=2\""))
        XCTAssertTrue(rendered.contains("target=\"_self\""))
        XCTAssertTrue(rendered.contains("default-src 'none'"))
        XCTAssertFalse(rendered.contains("https://example.com/hidden"))
    }

    func testReorderRetainsIdentityMediaAndSyncHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let parts: [NotePart] = [.init(text: "A"), .init(image: Data([1,2,3]), imageMIME: "image/png"), .init(html: "<b>C</b>")]
        let note = Note(title: "Original", tags: ["Keep"], parts: parts)
        var library = NoteLibrary(notes: [note])
        try library.enrollSync(account: SyncAccount(provider: "icloud", namespace: "test", accountID: "reorder"), replaceLocalHistory: true)
        try library.save(to: url)
        let db = try SQLiteNoteRepository(legacyURL: url)
        let before = try db.snapshot()
        XCTAssertFalse(try db.movePart(in: note.id, from: 0, to: 1, expected: parts).changed)
        XCTAssertFalse(try db.movePart(in: note.id, from: 0, to: 4, expected: parts).changed)
        XCTAssertEqual(try db.snapshot(), before)
        XCTAssertTrue(try db.movePart(in: note.id, from: 0, to: 3, expected: parts).changed)
        let moved = [parts[1], parts[2], parts[0]]
        XCTAssertEqual(try db.note(note.id)?.parts, moved)
        XCTAssertFalse(try db.removePart(from: note.id, at: 0, expected: parts).changed)
        XCTAssertFalse(try db.movePart(in: note.id, from: 0, to: 2, expected: parts).changed)
        XCTAssertTrue(try db.movePart(in: note.id, from: 2, to: 0, expected: moved).changed)
        XCTAssertEqual(try db.note(note.id), note)
        let after = try db.snapshot()
        XCTAssertEqual(after.syncEnrollment, before.syncEnrollment)
        XCTAssertEqual(after.syncJournal?.revisions.count, (before.syncJournal?.revisions.count ?? 0) + 2)
        XCTAssertEqual(try db.count(), 1)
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
