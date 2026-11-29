import XCTest
import SQLite3
@testable import ClipCore

final class SQLiteNoteRepositoryTests: XCTestCase {
    func testExistingWriterNeverCreatesMissingLibrary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("notes.json")
        let path = url.deletingPathExtension().appendingPathExtension("sqlite3")
        XCTAssertThrowsError(try SQLiteNoteRepository.openExistingWriter(legacyURL: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        let main = try SQLiteNoteRepository(legacyURL: url)
        let writer = try SQLiteNoteRepository.openExistingWriter(legacyURL: url)
        let id = try XCTUnwrap(writer.addClip(.init(text: "Saved on worker")).value)
        XCTAssertEqual(try SQLiteNoteRepository.readNote(id, legacyURL: url), try main.note(id))
        XCTAssertEqual(try main.count(), 1)
    }

    func testScopedRemoteProjectionMatchesFullProjection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let account = SyncAccount(provider: "icloud", namespace: "test", accountID: "scope")
        let a = Note(title: "Edited", tags: ["Shared"], parts: [.init(text: "A")])
        let b = Note(title: "Deleted", parts: [.init(text: "B")])
        let untouched = Note(title: "Untouched", tags: ["Keep"], parts: [.init(html: String(repeating: "Z", count: 2_000_000))])
        var initial = NoteLibrary(notes: [a,b,untouched])
        initial.setColor(.blue, for: "Shared")
        initial.setColor(.purple, for: "Keep")
        try initial.enrollSync(account: account, replaceLocalHistory: true)
        try initial.save(to: url)
        let database = try SQLiteNoteRepository(legacyURL: url)
        let before = try database.snapshot()
        let journal = try XCTUnwrap(before.syncJournal)
        let aRoot = try XCTUnwrap(journal.heads(for: .note(a.id)).first)
        let bRoot = try XCTUnwrap(journal.heads(for: .note(b.id)).first)
        let colorRoot = try XCTUnwrap(journal.heads(for: .tagColor("shared")).first)
        var edited = a; edited.title = "Remote"
        let c = Note(title: "New", parts: [.init(text: "C")])
        let remote = Array(journal.revisions.values) + [
            SyncRevision(key: aRoot.key, parents: [aRoot.id], value: .note(edited)),
            SyncRevision(key: aRoot.key, parents: [aRoot.id], value: .deleted),
            SyncRevision(key: bRoot.key, parents: [bRoot.id], value: .deleted),
            SyncRevision(key: colorRoot.key, parents: [colorRoot.id], value: .tagColor(.gray)),
            SyncRevision(key: .note(c.id), parents: [], value: .note(c))
        ]
        var expected = before
        try expected.ingestSyncRevisions(remote)
        let result = try SQLiteNoteRepository.prepareSync(legacyURL: url, remote: remote, account: account, limits: .review)
        XCTAssertEqual(result.downloaded, 5)
        XCTAssertEqual(try database.snapshot(), expected)
        XCTAssertEqual(try database.note(untouched.id), untouched)
        XCTAssertEqual(try database.metadata().conflictCount, 1)
        XCTAssertNil(try database.note(b.id))
        XCTAssertEqual(try database.colors()["keep"], .purple)
        let retry = try SQLiteNoteRepository.prepareSync(legacyURL: url, remote: remote, account: account, limits: .review)
        XCTAssertEqual(retry.downloaded, 0)
        XCTAssertEqual(try database.snapshot(), expected)
    }

    func testLegacyMigrationAndKeysetPagination() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let sameTime = Date(timeIntervalSinceReferenceDate: 100)
        let notes = (0..<1000).map { index in
            Note(title: "Clip \(index)", createdAt: sameTime, tags: index.isMultiple(of: 2) ? ["Journal"] : [],
                 parts: [NotePart(html: "<p>Full body</p>", text: "Details \(index)", sourceURL: "https://example.com/")])
        }
        var legacy = NoteLibrary(notes: notes)
        legacy.setColor(.blue, for: "Journal")
        try legacy.enrollSync(account: SyncAccount(provider: "icloud", namespace: "test", accountID: "example"),
                              replaceLocalHistory: true)
        try legacy.save(to: url)
        let original = try Data(contentsOf: url)

        let database = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertEqual(try database.enrollment, legacy.syncEnrollment)
        XCTAssertEqual(try database.colors(), legacy.syncColors)
        XCTAssertEqual(try database.tagCounts()["Journal"], 500)
        XCTAssertEqual(try database.count(filter: .untagged), 500)
        XCTAssertEqual(try database.count(query: "details 999"), 1)
        XCTAssertEqual(try database.note(notes[999].id), notes[999])
        XCTAssertEqual(try SQLiteNoteRepository.readNote(notes[999].id, legacyURL: url), notes[999])
        XCTAssertEqual(try database.snapshot().syncJournal, legacy.syncJournal)

        var cursor: SQLiteNoteRepository.Row?
        var visited: [UUID] = []
        while true {
            let page = try database.page(query: "", filter: .all, after: cursor, limit: 40)
            guard let last = page.last else { break }
            XCTAssertLessThanOrEqual(page.count, 40)
            visited += page.map(\.id)
            cursor = last
        }
        XCTAssertEqual(visited, notes.map(\.id).sorted { $0.uuidString < $1.uuidString })

        let previous = try database.snapshot()
        var edited = previous
        edited.delete([notes[999].id])
        try edited.recordLocalChanges(from: previous)
        try database.save(edited, previous: previous)
        XCTAssertNil(try SQLiteNoteRepository.readNote(notes[999].id, legacyURL: url))
        XCTAssertEqual(try SQLiteNoteRepository(legacyURL: url).count(), 999)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testBatchPageTagsPreserveOrderAndFilteredPagination() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let now = Date(timeIntervalSinceReferenceDate: 123)
        let notes = (0..<130).map { index in
            Note(title: "Item \(index)", createdAt: now, tags: index.isMultiple(of: 3) ? [] : ["Zeta", "Alpha", "Shared"],
                 parts: [.init(text: "Text \(index)")])
        }
        try NoteLibrary(notes: notes).save(to: url)
        let db = try SQLiteNoteRepository(legacyURL: url)
        let lookup = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0.tags) })
        let first = try SQLiteNoteRepository.readPage(legacyURL: url, query: "", filter: .all, after: nil, limit: 100)
        XCTAssertEqual(first.rows.count, 100)
        XCTAssertEqual(first.total, 130)
        let second = try SQLiteNoteRepository.readPage(legacyURL: url, query: "", filter: .all, after: first.rows.last, limit: 100)
        XCTAssertEqual(second.rows.count, 30)
        let rows = first.rows + second.rows
        XCTAssertEqual(Set(rows.map(\.id)).count, 130)
        for row in rows { XCTAssertEqual(row.tags, lookup[row.id]) }
        let filtered = try db.page(query: "", filter: .tag("Shared"), after: nil, limit: 100)
        XCTAssertEqual(filtered.count, 86)
        XCTAssertTrue(filtered.allSatisfy { $0.tags == lookup[$0.id] && $0.tags.contains("Shared") })
        XCTAssertTrue(try db.page(query: "not found", filter: .all, after: nil, limit: 40).isEmpty)
    }

    func testScopedMutationsPreserveOtherNotesColorsAndHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let notes = (0..<100).map { index in
            Note(title: "Clip \(index)", createdAt: Date(timeIntervalSinceReferenceDate: Double(index)), tags: ["Keep"],
                 parts: [.init(text: "Body \(index)", image: Data(repeating: UInt8(index), count: 4096))])
        }
        var original = NoteLibrary(notes: notes)
        original.setColor(.purple, for: "Keep")
        let account = SyncAccount(provider: "icloud", namespace: "test", accountID: "test")
        try original.enrollSync(account: account, replaceLocalHistory: true)
        try original.save(to: url)
        let database = try SQLiteNoteRepository(legacyURL: url)
        let before = try database.snapshot()
        let edit = try database.editClip(notes[3].id, title: "Edited", tags: ["New"], colors: ["New": .blue])
        XCTAssertTrue(edit.value && edit.changed)
        XCTAssertEqual(try database.note(notes[3].id)?.parts, notes[3].parts)
        XCTAssertFalse(try database.editClip(notes[3].id, title: "Edited", tags: ["New"], colors: ["New": .blue]).changed)
        let absent = try database.editClip(UUID(), title: "Absent", tags: [], colors: ["Keep": .blue])
        XCTAssertFalse(absent.value)
        XCTAssertFalse(absent.changed)
        let merged = try XCTUnwrap(database.mergeClips([notes[1].id, notes[2].id]).value)
        XCTAssertEqual(try database.note(merged)?.parts, notes[1].parts + notes[2].parts)
        XCTAssertEqual(try database.note(notes[1].id), notes[1])
        let added = try XCTUnwrap(database.addClip(.init(text: "Added")).value)
        XCTAssertTrue(try database.deleteClips([notes[4].id]).changed)
        XCTAssertFalse(try database.deleteClips([notes[4].id]).changed)
        let after = try database.snapshot()
        XCTAssertEqual(after.notes.count, 101)
        XCTAssertEqual(after.syncColors["keep"], .purple)
        XCTAssertEqual(after.syncColors["new"], .blue)
        XCTAssertEqual(after.syncEnrollment, before.syncEnrollment)
        for note in notes where note.id != notes[3].id && note.id != notes[4].id {
            XCTAssertEqual(try database.note(note.id), note)
        }
        let journal = try XCTUnwrap(after.syncJournal)
        let old = try XCTUnwrap(before.syncJournal)
        for (id, revision) in old.revisions { XCTAssertEqual(journal.revisions[id], revision) }
        XCTAssertEqual(journal.revisions.count, old.revisions.count + 5)
        XCTAssertEqual(journal.heads(for: .note(notes[4].id)).first?.value, .deleted)
        XCTAssertEqual(journal.heads(for: .note(added)).first?.value, try database.note(added).map(SyncValue.note))

        let key = SyncKey.note(notes[5].id)
        let parent = try XCTUnwrap(journal.heads(for: key).first)
        var changed = notes[5]; changed.title = "Remote"
        try database.modify { library in
            try library.ingestSyncRevisions([
                SyncRevision(key: key, parents: [parent.id], value: .note(changed)),
                SyncRevision(key: key, parents: [parent.id], value: .deleted)
            ])
        }
        let conflicted = try database.snapshot()
        XCTAssertThrowsError(try database.deleteClips([notes[5].id, notes[6].id]))
        XCTAssertEqual(try database.snapshot(), conflicted)
    }

    func testMetadataAndAppendTagFromLatestStoredNote() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let db = try SQLiteNoteRepository(legacyURL: url)
        let id = try XCTUnwrap(db.addClip(.init(text: "Body"), title: "Original").value)
        let first = try db.metadata()
        XCTAssertEqual(first.totalCount, 1)
        XCTAssertEqual(first.untaggedCount, 1)
        XCTAssertTrue(first.tagCounts.isEmpty)
        let secondWriter = try SQLiteNoteRepository(legacyURL: url)
        _ = try secondWriter.editClip(id, title: "Latest", tags: ["Existing"], colors: ["Existing": .purple])
        XCTAssertTrue(try db.appendTag("Suggested", to: id).changed)
        XCTAssertEqual(try db.note(id)?.title, "Latest")
        XCTAssertEqual(try db.note(id)?.tags, ["Existing", "Suggested"])
        let current = try db.metadata()
        XCTAssertEqual(current.totalCount, 1)
        XCTAssertEqual(current.untaggedCount, 0)
        XCTAssertEqual(current.tagCounts, ["Existing": 1, "Suggested": 1])
        XCTAssertEqual(current.colors["existing"], .purple)
        XCTAssertEqual(current.revisionCount, first.revisionCount + 3)
        XCTAssertFalse(try db.appendTag("suggested", to: id).changed)
        XCTAssertEqual(try db.metadata(), current)
        XCTAssertFalse(try db.appendTag("Missing", to: UUID()).value)
        XCTAssertEqual(try db.metadata(), current)
    }

    func testExistingSQLiteSchemaMigratesWithoutChangingNotesOrHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let original = Note(title: "Existing", tags: ["Work"],
                            parts: [.init(html: "<svg></svg>", text: "Body", image: Data([1, 2, 3]))])
        var legacy = NoteLibrary(notes: [original])
        legacy.setColor(.purple, for: "Work")
        let account = SyncAccount(provider: "icloud", namespace: "test", accountID: "migration")
        try legacy.enrollSync(account: account, replaceLocalHistory: true)
        try legacy.save(to: url)
        let before: NoteLibrary
        do {
            let database = try SQLiteNoteRepository(legacyURL: url)
            before = try database.snapshot()
        }
        // Recreate the previous SQLite schema on this disposable fixture.
        // No live library is read or modified.
        do {
            var handle: OpaquePointer?
            let path = url.deletingPathExtension().appendingPathExtension("sqlite3").path
            XCTAssertEqual(sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            guard let handle else { return XCTFail("Fixture database unavailable") }
            defer { sqlite3_close(handle) }
            XCTAssertEqual(sqlite3_exec(handle, "ALTER TABLE notes DROP COLUMN marker", nil, nil, nil), SQLITE_OK)
        }
        let upgraded = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertEqual(try upgraded.snapshot(), before)
        XCTAssertEqual(try upgraded.page(query: "", filter: .all, after: nil, limit: 40).first?.id, original.id)
        XCTAssertNil(try upgraded.note(original.id)?.marker)
        XCTAssertEqual(try upgraded.enrollment, before.syncEnrollment)
        XCTAssertEqual(try upgraded.colors()["work"], .purple)
        let marker = ClipMarker(kind: .important, color: try XCTUnwrap(TagColor(rawValue: "#123456")))
        _ = try upgraded.editClip(original.id, title: original.title, tags: original.tags, colors: [:], marker: marker, updateMarker: true)
        let reopened = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertEqual(try reopened.note(original.id)?.marker, marker)
        XCTAssertEqual(try reopened.note(original.id)?.parts, original.parts)
        XCTAssertEqual(try reopened.enrollment, before.syncEnrollment)
    }

    func testCustomColorsAndMarkerRoundTripAndSync() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let color = try XCTUnwrap(TagColor(rawValue: "#12abEF"))
        XCTAssertEqual(color.rawValue, "#12ABEF")
        XCTAssertNil(TagColor(rawValue: "#BAD"))
        XCTAssertEqual(try JSONDecoder().decode(TagColor.self, from: Data("\"purple\"".utf8)), .purple)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(TagColor.blue), as: UTF8.self), "\"blue\"")
        let original = Note(title: "Legacy", parts: [.init(text: "Content")])
        try NoteLibrary(notes: [original]).save(to: url)
        let db = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertNil(try db.note(original.id)?.marker)
        let before = try db.snapshot()
        let mark = ClipMarker(kind: .favorite, color: color)
        XCTAssertTrue(try db.editClip(original.id, title: "Legacy", tags: ["Work"], colors: ["Work": color], marker: mark, updateMarker: true).changed)
        XCTAssertEqual(try db.note(original.id)?.marker, mark)
        XCTAssertEqual(try db.page(query: "", filter: .all, after: nil, limit: 40).first?.marker, mark)
        XCTAssertEqual(try db.colors()["work"], color)
        let after = try db.snapshot()
        var remote = before
        try remote.ingestSyncRevisions(Array(try XCTUnwrap(after.syncJournal).revisions.values))
        XCTAssertEqual(remote.notes.first?.marker, mark)
        XCTAssertEqual(remote.color(for: "Work"), color)
        let reopened = try SQLiteNoteRepository(legacyURL: url)
        XCTAssertEqual(try reopened.note(original.id)?.marker, mark)
        _ = try reopened.editClip(original.id, title: "Edited", tags: ["Work"], colors: [:])
        XCTAssertEqual(try reopened.note(original.id)?.marker, mark)
        _ = try reopened.editClip(original.id, title: "Edited", tags: ["Work"], colors: [:], updateMarker: true)
        XCTAssertNil(try reopened.note(original.id)?.marker)
    }

    func testStorageUsageSeparatesEmbeddedMediaFromDocuments() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let svg = "<svg><path /></svg>"
        let html = """
            <p>正文</p><img src="https://example.test/external.png">
            <img src="data:image/png;base64,AQID">
            <span style="background:url(data:image/png;base64,AQI=)"></span>
            <video src="data:video/mp4;base64,AQIDBA=="></video>
            <audio src="data:audio/mpeg;base64,AQ=="></audio>
            \(svg)<img src="data:image/svg+xml,%3Csvg%2F%3E">
            """
        let document = """
            <p>正文</p><img src="https://example.test/external.png">
            <img src="">
            <span style="background:url()"></span>
            <video src=""></video>
            <audio src=""></audio>
            <img src="">
            """
        let note = Note(title: "Media", parts: [NotePart(html: html, text: "文字", image: Data([0, 1]))])
        let library = NoteLibrary(notes: [note])
        try library.save(to: url)
        let database = try SQLiteNoteRepository(legacyURL: url)
        let usage = try SQLiteNoteRepository.readStorageContentUsage(legacyURL: url)
        XCTAssertEqual(usage.documentBytes, Int64(document.utf8.count + "文字".utf8.count))
        XCTAssertEqual(usage.imageBytes, 7)
        XCTAssertEqual(usage.svgBytes, Int64(svg.utf8.count + "<svg/>".utf8.count))
        XCTAssertEqual(usage.videoBytes, 4)
        XCTAssertEqual(usage.audioBytes, 1)
        XCTAssertEqual(try database.note(note.id), note)
    }

    func testFileMediaReferencePersistsWithoutMovieBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let source = directory.appendingPathComponent("fixture.mp4")
        let bytes = Data(repeating: 0xAB, count: 800_000)
        try bytes.write(to: source)
        let files = MediaFileStore(root: directory.appendingPathComponent("Media"))
        let reference = try files.importMovie(from: source, maxBytes: 800_000)
        let part = NotePart(captureMode: "screen-recording", mediaFile: reference)
        XCTAssertFalse(part.isEmpty)
        XCTAssertLessThan(try JSONEncoder().encode(part).count, 1024)
        XCTAssertFalse(part.renderedHTML.contains("file:"))
        XCTAssertFalse(part.renderedHTML.contains(reference.id.uuidString))
        let database = try SQLiteNoteRepository(legacyURL: url)
        let id = try database.modify { library in
            let previous = library
            let id = try XCTUnwrap(library.add(part, title: "Recording"))
            try library.recordLocalChanges(from: previous)
            return id
        }
        let restored = try XCTUnwrap(SQLiteNoteRepository.readNote(id, legacyURL: url))
        XCTAssertEqual(restored.parts, [part])
        XCTAssertEqual(restored.media.first?.fileReference, reference)
        XCTAssertNil(restored.media.first?.embedded)
        XCTAssertEqual(NoteMedia.extract(from: [part, part]).count, 1)
        let journal = try XCTUnwrap(database.snapshot().syncJournal)
        XCTAssertLessThan(try JSONEncoder().encode(journal).count, 4096)
        XCTAssertEqual(try Data(contentsOf: files.file(for: reference)), bytes)
        let old = try JSONDecoder().decode(NotePart.self, from: Data(#"{"text":"legacy"}"#.utf8))
        XCTAssertNil(old.mediaFile)
        XCTAssertEqual(old.text, "legacy")
        let hostile = NotePart(html: "<video src='file:///etc/passwd'></video>")
        XCTAssertTrue(NoteMedia.extract(from: [hostile]).isEmpty)
    }

    func testBackgroundPagesAndSyncKeepLocalChanges() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.json")
        let database = try SQLiteNoteRepository(legacyURL: url)
        let account = SyncAccount(provider: "icloud", namespace: "test", accountID: "example")
        let id = try database.modify { library in
            let id = try XCTUnwrap(library.add(NotePart(text: "First local clip")))
            try library.enrollSync(account: account, replaceLocalHistory: true)
            return id
        }
        let localHistory = try XCTUnwrap(database.snapshot().syncJournal)
        let unchanged = try SQLiteNoteRepository.prepareSync(legacyURL: url, remote: [], account: account, limits: .review)
        XCTAssertEqual(unchanged.downloaded, 0)
        XCTAssertEqual(unchanged.plan.outgoing.count, 1)

        let remote = Note(title: "From iCloud", parts: [.init(text: "Second clip")])
        let record = SyncRevision(key: .note(remote.id), parents: [], value: .note(remote))
        try database.modify { library in
            let before = library
            library.update(id, title: "Edited locally", tags: ["Working"])
            try library.recordLocalChanges(from: before)
        }
        let prepared = try SQLiteNoteRepository.prepareSync(legacyURL: url, remote: [record], account: account, limits: .review)
        XCTAssertEqual(prepared.downloaded, 1)
        XCTAssertEqual(prepared.plan.outgoing.count, localHistory.revisions.count + 1)
        XCTAssertEqual(try database.note(id)?.title, "Edited locally")
        XCTAssertEqual(try database.note(remote.id), remote)

        let first = try SQLiteNoteRepository.readPage(legacyURL: url, query: "", filter: .all, after: nil, limit: 1)
        XCTAssertEqual(first.total, 2)
        let next = try SQLiteNoteRepository.readPage(legacyURL: url, query: "", filter: .all, after: first.rows.first, limit: 1)
        XCTAssertNil(next.total)
        XCTAssertEqual(Set((first.rows + next.rows).map(\.id)), [id, remote.id])
        XCTAssertTrue(try SQLiteNoteRepository.matchesFilter(.tag("Working"), note: id, legacyURL: url))

        try database.modify { try $0.setSyncPaused(true, account: account) }
        XCTAssertThrowsError(try SQLiteNoteRepository.prepareSync(legacyURL: url, remote: [record], account: account, limits: .review))
    }
}
