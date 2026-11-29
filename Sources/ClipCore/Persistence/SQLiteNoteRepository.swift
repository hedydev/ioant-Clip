import Foundation
import SQLite3

/// Each connection is confined to its caller. Note bodies are loaded on request.
public final class SQLiteNoteRepository {
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let title: String
        public let createdAt: Date
        public let summary: String
        public let sourceURL: String?
        public let tags: [String]
        public let marker: ClipMarker?
    }

    public struct Error: LocalizedError {
        public let errorDescription: String?
    }

    private let db: OpaquePointer
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(legacyURL: URL) throws {
        let url = Self.databaseURL(for: legacyURL)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        db = try Self.open(url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
        try execute("PRAGMA foreign_keys = ON")
        try transaction {
            try execute("""
                CREATE TABLE IF NOT EXISTS notes (
                    id TEXT PRIMARY KEY, created REAL NOT NULL, title TEXT NOT NULL,
                    summary TEXT NOT NULL, source TEXT, search TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS notes_recent ON notes(created DESC, id ASC);
                CREATE TABLE IF NOT EXISTS parts (
                    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(note_id, position)
                );
                CREATE TABLE IF NOT EXISTS tags (
                    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                    position INTEGER NOT NULL, key TEXT NOT NULL, name TEXT NOT NULL,
                    PRIMARY KEY(note_id, position)
                );
                CREATE INDEX IF NOT EXISTS tags_key ON tags(key, note_id);
                CREATE TABLE IF NOT EXISTS colors (key TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS revisions (id TEXT PRIMARY KEY, payload BLOB NOT NULL);
                CREATE TABLE IF NOT EXISTS library_state (key TEXT PRIMARY KEY, payload BLOB NOT NULL);
                """)
            let columns = try query("PRAGMA table_info(notes)") { string($0, 1) }
            if !columns.contains("marker") {
                try execute("ALTER TABLE notes ADD COLUMN marker BLOB")
            }
            if try state("initialized") == nil {
                var legacy = try NoteLibrary.load(from: legacyURL)
                try legacy.initializeSyncJournal()
                try write(legacy, previous: NoteLibrary())
                try saveState("initialized", Data([1]))
            }
        }
    }

    private init(readOnlyAt url: URL) throws {
        db = try Self.open(url, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
    }

    public struct Page: Sendable {
        public let rows: [Row]
        public let total: Int?
    }

    public static func readPage(legacyURL: URL, query: String, filter: TagFilter, after: Row?, limit: Int) throws -> Page {
        let reader = try Self(readOnlyAt: databaseURL(for: legacyURL))
        return try reader.transaction(begin: "BEGIN") {
            let count: Int? = after == nil ? try reader.count(query: query, filter: filter) : nil
            try Task.checkCancellation()
            let rows = try reader.page(query: query, filter: filter, after: after, limit: limit)
            return Page(rows: rows, total: count)
        }
    }

    public static func matchesFilter(_ filter: TagFilter, note id: UUID, legacyURL: URL) throws -> Bool {
        let reader = try Self(readOnlyAt: databaseURL(for: legacyURL))
        let (condition, args) = reader.predicate("", filter)
        return try reader.query("SELECT 1 FROM notes n" + condition + " AND n.id = ?",
                                args + [.text(id.uuidString)]) { _ in true }.first ?? false
    }

    public static func readNote(_ id: UUID, legacyURL: URL) throws -> Note? {
        let reader = try Self(readOnlyAt: databaseURL(for: legacyURL))
        // A concurrent edit may update the note row, parts and tags in one
        // transaction. Read all three from the same SQLite snapshot.
        return try reader.transaction(begin: "BEGIN") {
            try Task.checkCancellation()
            return try reader.note(id)
        }
    }

    public static func readStorageContentUsage(legacyURL: URL) throws -> StorageContentUsage {
        let reader = try Self(readOnlyAt: databaseURL(for: legacyURL))
        var usage = StorageContentUsage()
        let _: [Void] = try reader.query("SELECT payload FROM parts") { row in
            try Task.checkCancellation()
            usage.add(try reader.decoder.decode(NotePart.self, from: reader.blob(row, 0)))
        }
        return usage
    }

    private static func databaseURL(for legacyURL: URL) -> URL {
        legacyURL.deletingPathExtension().appendingPathExtension("sqlite3")
    }

    private static func open(_ url: URL, flags: Int32) throws -> OpaquePointer {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Error(errorDescription: "Unable to open the SQLite library.")
        }
        sqlite3_busy_timeout(handle, 3000)
        return handle
    }

    deinit { sqlite3_close(db) }

    public var enrollment: SyncEnrollment? {
        get throws { try state("enrollment").map { try decoder.decode(SyncEnrollment.self, from: $0) } }
    }

    public func colors() throws -> [String: TagColor] {
        try query("SELECT key, payload FROM colors") {
            (string($0, 0), try decoder.decode(TagColor.self, from: blob($0, 1)))
        }.reduce(into: [:]) { $0[$1.0] = $1.1 }
    }

    public func tagCounts() throws -> [String: Int] {
        try query("SELECT MIN(name), COUNT(DISTINCT note_id) FROM tags GROUP BY key") {
            (string($0, 0), Int(sqlite3_column_int64($0, 1)))
        }.reduce(into: [:]) { $0[$1.0] = $1.1 }
    }

    public func count(query text: String = "", filter: TagFilter = .all) throws -> Int {
        let (condition, args) = predicate(text, filter)
        return try query("SELECT COUNT(*) FROM notes n" + condition, args) {
            Int(sqlite3_column_int64($0, 0))
        }.first ?? 0
    }

    public func page(query text: String, filter: TagFilter, after: Row?, limit: Int) throws -> [Row] {
        let (condition, filters) = predicate(text, filter)
        var sql = "SELECT n.id, n.created, n.title, n.summary, n.source, n.marker FROM notes n" + condition
        var args = filters
        if let after {
            sql += " AND (n.created < ? OR (n.created = ? AND n.id > ?))"
            let time = after.createdAt.timeIntervalSinceReferenceDate
            args += [.real(time), .real(time), .text(after.id.uuidString)]
        }
        sql += " ORDER BY n.created DESC, n.id ASC LIMIT ?"
        args.append(.integer(max(1, min(100, limit))))
        let rows: [Row] = try query(sql, args) { row in
            try Task.checkCancellation()
            return Row(id: try uuid(row, 0), title: string(row, 2),
                       createdAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 1)),
                       summary: string(row, 3), sourceURL: optionalString(row, 4), tags: [], marker: try marker(row, 5))
        }
        guard !rows.isEmpty else { return [] }
        try Task.checkCancellation()
        // At most 100 IDs; a single indexed query retrieves ordered tags for
        // the entire page. The static readPage caller holds a read transaction.
        let placeholders = Array(repeating: "?", count: rows.count).joined(separator: ",")
        let pairs: [(UUID, String)] = try query(
            "SELECT note_id, name FROM tags WHERE note_id IN (" + placeholders + ") ORDER BY note_id, position",
            rows.map { .text($0.id.uuidString) }
        ) { row in
            try Task.checkCancellation()
            return (try uuid(row, 0), string(row, 1))
        }
        var tagsByID: [UUID: [String]] = [:]
        for (id, tag) in pairs { tagsByID[id, default: []].append(tag) }
        return rows.map { row in
            Row(id: row.id, title: row.title, createdAt: row.createdAt, summary: row.summary,
                sourceURL: row.sourceURL, tags: tagsByID[row.id] ?? [], marker: row.marker)
        }
    }

    public var conflictCount: Int {
        get throws {
            guard let data = try state("conflictCount") else { return 0 }
            return try decoder.decode(Int.self, from: data)
        }
    }

    public func contains(_ id: UUID) throws -> Bool {
        try query("SELECT 1 FROM notes WHERE id = ?", [.text(id.uuidString)]) { _ in true }.first ?? false
    }

    public func note(_ id: UUID) throws -> Note? {
        try query("SELECT created, title, marker FROM notes WHERE id = ?", [.text(id.uuidString)]) { row in
            let parts = try query("SELECT payload FROM parts WHERE note_id = ? ORDER BY position", [.text(id.uuidString)]) {
                try decoder.decode(NotePart.self, from: blob($0, 0))
            }
            return Note(id: id, title: string(row, 1),
                        createdAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 0)),
                        tags: try tags(id), parts: parts, marker: try marker(row, 2))
        }.first
    }

    public func snapshot() throws -> NoteLibrary {
        let ids = try query("SELECT id FROM notes ORDER BY created DESC, id ASC") { try uuid($0, 0) }
        let notes = try ids.compactMap(note)
        return NoteLibrary(storedNotes: notes, colors: try colors(), journal: try readJournal(), enrollment: try enrollment)
    }

    public static func readSyncJournal(legacyURL: URL) throws -> SyncJournal {
        let reader = try Self(readOnlyAt: databaseURL(for: legacyURL))
        return try reader.readJournal()
    }

    private func readJournal() throws -> SyncJournal {
        let revisions = try query("SELECT payload FROM revisions") {
            try Task.checkCancellation()
            return try decoder.decode(SyncRevision.self, from: blob($0, 0))
        }
        var journal = SyncJournal()
        try journal.ingest(revisions)
        return journal
    }

    public static func prepareSync(legacyURL: URL, remote: [SyncRevision], account: SyncAccount,
                                   limits: SyncLimits) throws -> SyncCycle.Preparation {
        let url = databaseURL(for: legacyURL)
        let reader = try Self(readOnlyAt: url)
        let journal = try reader.transaction(begin: "BEGIN") {
            guard let enrollment = try reader.enrollment else { throw SyncSessionError.notEnrolled }
            guard enrollment.account == account else { throw SyncSessionError.accountMismatch }
            guard !enrollment.isPaused else { throw SyncSessionError.paused }
            try Task.checkCancellation()
            return try reader.readJournal()
        }
        let prepared = try SyncCycle.prepare(local: journal, remote: remote, limits: limits)
        guard prepared.downloaded > 0 else { return prepared }

        let writer = try Self(syncWriterAt: url)
        return try writer.transaction {
            // Re-read under the write lock so an intervening local edit or pause survives.
            guard let enrollment = try writer.enrollment else { throw SyncSessionError.notEnrolled }
            guard enrollment.account == account else { throw SyncSessionError.accountMismatch }
            guard !enrollment.isPaused else { throw SyncSessionError.paused }
            let journal = try writer.readJournal()
            let latest = try SyncCycle.prepare(local: journal, remote: remote, limits: limits)
            guard latest.downloaded > 0 else { return latest }
            let affected = Set(remote.lazy.filter { journal.revisions[$0.id] == nil }.map(\.key))
            let ids = Set(affected.compactMap { key -> UUID? in
                if case .note(let id) = key { return id }; return nil
            })
            let colorKeys = Set(affected.compactMap { key -> String? in
                if case .tagColor(let name) = key { return name }; return nil
            })
            let previous = try writer.selection(ids: ids, colorKeys: colorKeys, journal: journal, enrollment: enrollment)
            var merged = journal
            try merged.ingest(remote)
            let projected = LibrarySyncProjection.project(notes: previous.notes, colors: previous.syncColors,
                                                          journal: merged, keys: affected)
            let next = NoteLibrary(storedNotes: projected.notes, colors: projected.colors,
                                   journal: merged, enrollment: enrollment)
            try Task.checkCancellation()
            // Both projections have the same scope. write() sees the complete
            // journals but never interprets unrelated notes as deleted.
            try writer.write(next, previous: previous)
            return latest
        }
    }

    /// Background mutations operate only on an already initialized library.
    /// Opening a worker must never create an empty replacement or repeat
    /// schema migration. The app's initial repository owns that lifecycle.
    public static func openExistingWriter(legacyURL: URL) throws -> SQLiteNoteRepository {
        let writer = try Self(syncWriterAt: databaseURL(for: legacyURL))
        guard try writer.state("initialized") == Data([1]) else {
            throw SyncSessionError.persistenceFailed
        }
        return writer
    }

    private init(syncWriterAt url: URL) throws {
        db = try Self.open(url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX)
        try execute("PRAGMA foreign_keys = ON")
    }

    /// Drain one inbox on a caller-owned background worker. Open a writer
    /// only for a valid candidate; recheck identity inside the write
    /// transaction so a concurrent sync cannot cause a duplicate revision.
    /// CaptureInbox removes a file only after the transaction commits.
    public static func drainCaptureInbox(directory: URL, legacyURL: URL) throws -> CaptureInbox.Result {
        var connection: SQLiteNoteRepository?
        return try CaptureInbox.drain(directory: directory) { id, read in
            if connection == nil {
                connection = try Self(syncWriterAt: databaseURL(for: legacyURL))
            }
            guard let writer = connection else { throw SyncSessionError.persistenceFailed }
            if try writer.contains(id) { return false }
            let capture = try read()
            return try writer.insertCapture(capture, id: id)
        }
    }

    private func insertCapture(_ capture: WebCapture, id: UUID) throws -> Bool {
        try modifySelection(ids: [id]) { next in
            if next.notes.contains(where: { $0.id == id }) { return false }
            guard next.add(capture.part, title: capture.title, id: id) != nil else {
                throw WebCapture.ImportError.empty
            }
            return true
        }.value
    }

    public struct MutationResult<Value> {
        public let value: Value
        public let changed: Bool
    }

    /// Only explicit operations may access a partial projection. Never pass
    /// that projection to the public save API or to enrollment/sync methods.
    private func modifySelection<Value>(ids: Set<UUID>, colorKeys: Set<String> = [],
                                        _ mutation: (inout NoteLibrary) throws -> Value) throws -> MutationResult<Value> {
        try transaction {
            guard try state("initialized") == Data([1]) else {
                throw SyncSessionError.persistenceFailed
            }
            let previous = try selection(ids: ids, colorKeys: colorKeys, journal: readJournal(), enrollment: nil)
            var next = previous
            let value = try mutation(&next)
            try next.recordLocalChanges(from: previous)
            try Task.checkCancellation()
            let changed = next != previous
            if changed { try write(next, previous: previous) }
            return MutationResult(value: value, changed: changed)
        }
    }

    /// The journal is always complete; only materialized note/color rows are scoped.
    private func selection(ids: Set<UUID>, colorKeys: Set<String>, journal: SyncJournal,
                           enrollment: SyncEnrollment?) throws -> NoteLibrary {
        let notes = try ids.compactMap { id -> Note? in
            try Task.checkCancellation()
            return try note(id)
        }.sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt
        }
        var palette: [String: TagColor] = [:]
        for key in colorKeys {
            if let color = try query("SELECT payload FROM colors WHERE key = ?", [.text(key)], row: {
                try decoder.decode(TagColor.self, from: blob($0, 0))
            }).first { palette[key] = color }
        }
        return NoteLibrary(storedNotes: notes, colors: palette, journal: journal, enrollment: enrollment)
    }

    public func addClip(_ part: NotePart, title: String? = nil) throws -> MutationResult<UUID?> {
        let id = UUID()
        return try modifySelection(ids: [id]) { $0.add(part, title: title, id: id) }
    }

    public struct EditBaseline: Equatable, Sendable {
        public let title: String
        public let tags: [String]
        public let marker: ClipMarker?
        public init(_ note: Note) {
            title = note.title; tags = note.tags; marker = note.marker
        }
    }

    public func editClip(_ id: UUID, title: String, tags: [String], colors: [String: TagColor], marker: ClipMarker? = nil, updateMarker: Bool = false, expected: EditBaseline? = nil) throws -> MutationResult<Bool> {
        let keys = Set(colors.keys.map(TagColor.key)).filter { !$0.isEmpty }
        return try modifySelection(ids: [id], colorKeys: keys) { library in
            guard let current = library.notes.first(where: { $0.id == id }),
                  expected == nil || expected == EditBaseline(current) else { return false }
            library.update(id, title: title, tags: tags)
            if updateMarker { library.setMarker(marker, for: id) }
            for (tag, color) in colors { library.setColor(color, for: tag) }
            return true
        }
    }

    public func deleteClips(_ ids: Set<UUID>) throws -> MutationResult<Bool> {
        try modifySelection(ids: ids) { library in
            library.delete(ids)
            return true
        }
    }

    public func insertParts(from source: UUID, into target: UUID, at position: Int, expected: [NotePart]) throws -> MutationResult<Bool> {
        try modifySelection(ids: [source, target]) { $0.insertParts(from: source, into: target, at: position, expected: expected) }
    }
    public func movePart(in target: UUID, from source: Int, to gap: Int, expected: [NotePart]) throws -> MutationResult<Bool> {
        try modifySelection(ids: [target]) { $0.movePart(in: target, from: source, to: gap, expected: expected) }
    }
    public func removePart(from target: UUID, at position: Int, expected: [NotePart]) throws -> MutationResult<Bool> {
        try modifySelection(ids: [target]) { $0.removePart(from: target, at: position, expected: expected) }
    }

    public func mergeClips(_ ids: Set<UUID>) throws -> MutationResult<UUID?> {
        try modifySelection(ids: ids) { library in
            // Do not create a partial merge when one of the confirmed sources
            // was removed by a concurrent device before this write starts.
            guard ids.count >= 2, Set(library.notes.map(\.id)) == ids else { return nil }
            return library.merge(ids)
        }
    }

    public struct Metadata: Equatable, Sendable {
        public let enrollment: SyncEnrollment?
        public let tagCounts: [String: Int]
        public let colors: [String: TagColor]
        public let conflictCount: Int
        public let totalCount: Int
        public let untaggedCount: Int
        public let revisionCount: Int
    }

    /// A coherent read snapshot even when sync or the inbox writes through
    /// another connection. A failed read publishes no partial metadata.
    public func metadata() throws -> Metadata {
        try transaction(begin: "BEGIN") {
            try Metadata(enrollment: enrollment, tagCounts: tagCounts(), colors: colors(),
                         conflictCount: conflictCount, totalCount: count(),
                         untaggedCount: count(filter: .untagged), revisionCount: revisionCount())
        }
    }

    public func appendTag(_ tag: String, to id: UUID) throws -> MutationResult<Bool> {
        try modifySelection(ids: [id]) { library in
            guard let current = library.notes.first(where: { $0.id == id }) else { return false }
            library.update(id, title: current.title, tags: current.tags + [tag])
            return true
        }
    }

    public func revisionCount() throws -> Int {
        try query("SELECT COUNT(*) FROM revisions") { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
    }

    @discardableResult
    public func modify<Value>(_ mutation: (inout NoteLibrary) throws -> Value) throws -> Value {
        try transaction {
            let previous = try snapshot()
            var next = previous
            let result = try mutation(&next)
            try Task.checkCancellation()
            if next != previous {
                try write(next, previous: previous)
            }
            return result
        }
    }

    public func save(_ library: NoteLibrary, previous: NoteLibrary) throws {
        try transaction { try write(library, previous: previous) }
    }

    private func write(_ library: NoteLibrary, previous: NoteLibrary) throws {
        let old = Dictionary(uniqueKeysWithValues: previous.notes.map { ($0.id, $0) })
        let newIDs = Set(library.notes.map(\.id))
        for id in old.keys where !newIDs.contains(id) {
            try execute("DELETE FROM notes WHERE id = ?", [.text(id.uuidString)])
        }
        for note in library.notes where old[note.id] != note {
            let id = Value.text(note.id.uuidString)
            let firstPart = note.parts.first
            let summary = String((firstPart?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
            let search = ([note.title] + note.tags + note.parts.map(\.text)).map(Self.searchKey).joined(separator: "\u{1F}")
            try execute("""
                INSERT INTO notes(id, created, title, summary, source, search, marker) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET created=excluded.created, title=excluded.title,
                    summary=excluded.summary, source=excluded.source, search=excluded.search, marker=excluded.marker
                """, [id, .real(note.createdAt.timeIntervalSinceReferenceDate), .text(note.title), .text(summary),
                       firstPart?.sourceURL.map(Value.text) ?? .null, .text(search),
                       try note.marker.map { .blob(try encoder.encode($0)) } ?? .null])
            if old[note.id]?.parts != note.parts {
                try execute("DELETE FROM parts WHERE note_id = ?", [id])
                for (index, part) in note.parts.enumerated() {
                    try execute("INSERT INTO parts VALUES (?, ?, ?)", [id, .integer(index), .blob(try encoder.encode(part))])
                }
            }
            if old[note.id]?.tags != note.tags {
                try execute("DELETE FROM tags WHERE note_id = ?", [id])
                for (index, tag) in note.tags.enumerated() {
                    try execute("INSERT INTO tags VALUES (?, ?, ?, ?)", [id, .integer(index), .text(TagColor.key(tag)), .text(tag)])
                }
            }
        }
        let oldColors = previous.syncColors
        let colors = library.syncColors
        for key in Set(oldColors.keys).union(colors.keys) where oldColors[key] != colors[key] {
            if let color = colors[key] {
                try execute("INSERT OR REPLACE INTO colors VALUES (?, ?)", [.text(key), .blob(try encoder.encode(color))])
            } else { try execute("DELETE FROM colors WHERE key = ?", [.text(key)]) }
        }
        let oldRevisions = previous.syncJournal?.revisions ?? [:]
        let revisions = library.syncJournal?.revisions ?? [:]
        for id in oldRevisions.keys where revisions[id] == nil {
            try execute("DELETE FROM revisions WHERE id = ?", [.text(id.uuidString)])
        }
        for (id, revision) in revisions where oldRevisions[id] != revision {
            try execute("INSERT OR REPLACE INTO revisions VALUES (?, ?)",
                        [.text(id.uuidString), .blob(try encoder.encode(revision))])
        }
        if previous.syncJournal != library.syncJournal {
            try saveState("conflictCount", encoder.encode(library.syncJournal?.conflictKeys.count ?? 0))
        }
        if previous.syncEnrollment != library.syncEnrollment {
            if let enrollment = library.syncEnrollment { try saveState("enrollment", encoder.encode(enrollment)) }
            else { try execute("DELETE FROM library_state WHERE key = 'enrollment'") }
        }
    }

    private func marker(_ row: OpaquePointer, _ column: Int32) throws -> ClipMarker? {
        guard sqlite3_column_type(row, column) != SQLITE_NULL else { return nil }
        return try decoder.decode(ClipMarker.self, from: blob(row, column))
    }

    private func tags(_ id: UUID) throws -> [String] {
        try query("SELECT name FROM tags WHERE note_id = ? ORDER BY position", [.text(id.uuidString)]) { string($0, 0) }
    }

    private func state(_ key: String) throws -> Data? {
        try query("SELECT payload FROM library_state WHERE key = ?", [.text(key)]) { blob($0, 0) }.first
    }

    private func saveState(_ key: String, _ data: Data) throws {
        try execute("INSERT OR REPLACE INTO library_state VALUES (?, ?)", [.text(key), .blob(data)])
    }

    private func predicate(_ text: String, _ filter: TagFilter) -> (String, [Value]) {
        var sql = " WHERE 1 = 1"
        var args: [Value] = []
        if !text.isEmpty {
            sql += " AND instr(n.search, ?) > 0"
            args.append(.text(Self.searchKey(text)))
        }
        switch filter {
        case .all: break
        case .untagged: sql += " AND NOT EXISTS (SELECT 1 FROM tags t WHERE t.note_id = n.id)"
        case .tag(let name):
            sql += " AND EXISTS (SELECT 1 FROM tags t WHERE t.note_id = n.id AND t.key = ?)"
            args.append(.text(TagColor.key(name)))
        }
        return (sql, args)
    }

    private static func searchKey(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private enum Value {
        case text(String), integer(Int), real(Double), blob(Data), null
    }

    private func failure() -> Error { Error(errorDescription: String(cString: sqlite3_errmsg(db))) }

    private func transaction<Value>(begin: String = "BEGIN IMMEDIATE", _ block: () throws -> Value) throws -> Value {
        try execute(begin)
        do {
            let result = try block()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String, _ args: [Value] = []) throws {
        if args.isEmpty {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
        } else {
            try statement(sql, args) { guard sqlite3_step($0) == SQLITE_DONE else { throw failure() } }
        }
    }

    private func query<T>(_ sql: String, _ args: [Value] = [], row: (OpaquePointer) throws -> T) throws -> [T] {
        try statement(sql, args) { cursor in
            var rows: [T] = []
            while true {
                switch sqlite3_step(cursor) {
                case SQLITE_ROW: rows.append(try row(cursor))
                case SQLITE_DONE: return rows
                default: throw failure()
                }
            }
        }
    }

    private func statement<T>(_ sql: String, _ args: [Value], run: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure() }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in args.enumerated() {
            let i = Int32(index + 1)
            let result: Int32
            switch value {
            case .text(let value): result = value.withCString { sqlite3_bind_text(stmt, i, $0, Int32(value.utf8.count), transient) }
            case .integer(let value): result = sqlite3_bind_int64(stmt, i, Int64(value))
            case .real(let value): result = sqlite3_bind_double(stmt, i, value)
            case .blob(let value):
                result = value.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32($0.count), transient) }
            case .null: result = sqlite3_bind_null(stmt, i)
            }
            guard result == SQLITE_OK else { throw failure() }
        }
        return try run(stmt)
    }

    private func uuid(_ stmt: OpaquePointer, _ column: Int32) throws -> UUID {
        guard let id = UUID(uuidString: string(stmt, column)) else { throw Error(errorDescription: "Invalid note identifier.") }
        return id
    }

    private func optionalString(_ stmt: OpaquePointer, _ column: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, column) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: ptr, count: Int(sqlite3_column_bytes(stmt, column))), as: UTF8.self)
    }

    private func string(_ stmt: OpaquePointer, _ column: Int32) -> String { optionalString(stmt, column) ?? "" }
    private func blob(_ stmt: OpaquePointer, _ column: Int32) -> Data {
        guard let ptr = sqlite3_column_blob(stmt, column) else { return Data() }
        return Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, column)))
    }
}
