import Foundation
import SQLite3

/// V2 owns its own database and asset root. No legacy migration, enrollment,
/// revision graph or network dependency. Each connection is caller-confined.
public final class ClipLocalRepository {
    public struct Error: LocalizedError {
        public let errorDescription: String?
    }
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let title: String
        public let createdAt: Date
        public let summary: String
        public let sourceURL: String?
        public let tags: [String]
        public let marker: ClipMarker?
    }
    public struct Record: Equatable, Sendable {
        public let row: Row
        public let parts: [StoredClipPart]
        public let generation: Int
    }
    /// A global tag survives removal of its last clip association.
    /// The stable ID is local; names remain the existing cloud wire format.
    public struct TagDefinition: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let name: String
        public let color: TagColor
        public let clipCount: Int
    }
    public struct Metadata: Equatable, Sendable {
        public let totalCount: Int
        public let untaggedCount: Int
        public let tagCounts: [String: Int]
        public let colors: [String: TagColor]
        public let tagDefinitions: [TagDefinition]
    }
    public struct Page: Sendable {
        public let rows: [Row]
        public let total: Int?
    }
    public struct Usage: Equatable, Sendable {
        public let clips: Int
        public let referencedAssets: Int
        public let referencedBytes: Int64
        public let retainedUnreferencedBytes: Int64
    }
    private struct IndexedPart {
        let part: StoredClipPart
        let search: String
        let summary: String
    }
    public let assets: ClipAssetStore
    private let db: OpaquePointer
    private let maximumLocalClips: Int?
    private let maximumCustomTags: Int?
    private let lease: ClipLibraryLease
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public convenience init(root: URL, create: Bool = true, maximumLocalClips: Int? = nil, maximumCustomTags: Int? = nil) throws {
        try self.init(root: root, create: create, exclusive: false, maximumLocalClips: maximumLocalClips, maximumCustomTags: maximumCustomTags)
    }

    private init(root: URL, create: Bool, exclusive: Bool, maximumLocalClips: Int? = nil, maximumCustomTags: Int? = nil) throws {
        self.maximumLocalClips = maximumLocalClips
        self.maximumCustomTags = maximumCustomTags
        let fm = FileManager.default
        if create { try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        lease = try ClipLibraryLease(root: root, exclusive: exclusive)
        assets = ClipAssetStore(root: root.appendingPathComponent("assets", isDirectory: true))
        var handle: OpaquePointer?
        guard sqlite3_open_v2(root.appendingPathComponent("library-v2.sqlite3").path, &handle,
                              SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0) | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            throw Error(errorDescription: "Unable to open V2 library.")
        }
        db = handle
        sqlite3_busy_timeout(db, 3000)
        try execute("PRAGMA foreign_keys = ON")
        if !create {
            let version = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
            guard version == 2 else { throw Error(errorDescription: "Unsupported V2 library schema.") }
            return
        }
        try transaction {
            let version = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
            guard version == 0 || version == 2 else { throw Error(errorDescription: "Unsupported V2 library schema.") }
            if version == 0 {
                guard create else { throw Error(errorDescription: "V2 library is not initialized.") }
                try execute("""
                    CREATE TABLE clips (
                        id TEXT PRIMARY KEY, title TEXT NOT NULL, title_search TEXT NOT NULL,
                        created REAL NOT NULL, marker BLOB, generation INTEGER NOT NULL
                    );
                    CREATE INDEX clips_recent ON clips(created DESC, id ASC);
                    CREATE TABLE clip_parts (
                        note_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                        position INTEGER NOT NULL, payload BLOB NOT NULL,
                        search TEXT NOT NULL, summary TEXT NOT NULL, source TEXT,
                        PRIMARY KEY(note_id, position)
                    );
                    CREATE TABLE clip_tags (
                        note_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                        position INTEGER NOT NULL, key TEXT NOT NULL, name TEXT NOT NULL,
                        PRIMARY KEY(note_id, position)
                    );
                    CREATE INDEX clip_tags_key ON clip_tags(key,note_id);
                    CREATE TABLE tag_colors (key TEXT PRIMARY KEY, payload BLOB NOT NULL);
                    CREATE TABLE assets (hash TEXT PRIMARY KEY, byte_count INTEGER NOT NULL CHECK(byte_count >= 0));
                    CREATE TABLE part_assets (
                        note_id TEXT NOT NULL, position INTEGER NOT NULL,
                        hash TEXT NOT NULL REFERENCES assets(hash),
                        PRIMARY KEY(note_id, position, hash),
                        FOREIGN KEY(note_id,position) REFERENCES clip_parts(note_id,position) ON DELETE CASCADE
                    );
                    CREATE INDEX part_assets_hash ON part_assets(hash);
                    CREATE TABLE capture_receipts (id TEXT PRIMARY KEY);
                    PRAGMA user_version = 2;
                    """)
            }
            // Additive V2 schema: existing clips stay local-only. Workers
            // never create tables or change schema.
            try execute("""
                CREATE TABLE IF NOT EXISTS tag_definitions (
                    id TEXT PRIMARY KEY, key TEXT UNIQUE NOT NULL, name TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS tag_suggestion_dismissals (
                    note_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                    key TEXT NOT NULL, PRIMARY KEY(note_id,key)
                );
                CREATE TABLE IF NOT EXISTS cloud_intents (
                    id TEXT PRIMARY KEY, account BLOB NOT NULL, clip_id TEXT NOT NULL,
                    payload BLOB NOT NULL, UNIQUE(account,clip_id)
                );
                CREATE TABLE IF NOT EXISTS cloud_intent_assets (
                    intent_id TEXT NOT NULL REFERENCES cloud_intents(id) ON DELETE CASCADE,
                    hash TEXT NOT NULL REFERENCES assets(hash),
                    PRIMARY KEY(intent_id,hash)
                );
                CREATE INDEX IF NOT EXISTS cloud_intent_assets_hash ON cloud_intent_assets(hash);
                CREATE TABLE IF NOT EXISTS cloud_active_account (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1), account BLOB NOT NULL
                );
                CREATE TABLE IF NOT EXISTS cloud_dispatches (
                    intent_id TEXT PRIMARY KEY REFERENCES cloud_intents(id) ON DELETE CASCADE,
                    manifest_generation TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS cloud_local_deletions (
                    clip_id TEXT PRIMARY KEY
                );
                CREATE TABLE IF NOT EXISTS cloud_conflict_copies (
                    account BLOB NOT NULL, clip_id TEXT NOT NULL, version TEXT NOT NULL,
                    copy_id TEXT NOT NULL UNIQUE,
                    PRIMARY KEY(account,clip_id,version)
                );
                CREATE TABLE IF NOT EXISTS cloud_acknowledged (
                    account BLOB NOT NULL, clip_id TEXT NOT NULL, entry BLOB NOT NULL,
                    PRIMARY KEY(account,clip_id)
                );
                """)
            // Additive migration from existing V2 associations. Never remove clips,
            // assets, cloud records or the previously chosen shared colors.
            let existingTags = try query("SELECT MIN(name) FROM clip_tags GROUP BY key") { string($0,0) }
            for tag in existingTags { _ = try ensureTag(tag) }
        }
    }
    deinit { sqlite3_close(db) }

    /// Stage assets before metadata transaction. Failed writes can leave
    /// unreferenced blobs; no physical deletion is allowed in S2.
    @discardableResult public func insert(_ note: Note, mediaFiles: [Int: URL] = [:], defaultTag: String? = nil) throws -> UUID {
        guard !note.parts.isEmpty, note.parts.allSatisfy({ !$0.isEmpty }),
              mediaFiles.keys.allSatisfy({ note.parts.indices.contains($0) }) else {
            throw Error(errorDescription: "Invalid clip content.")
        }
        let parts = try stageParts(note, mediaFiles: mediaFiles)
        try transaction {
            try insertRecord(id: note.id, title: note.title, created: note.createdAt,
                             marker: note.marker, tags: try captureTags(note.tags, defaultTag: defaultTag), parts: parts)
        }
        return note.id
    }

    private func stageParts(_ note: Note, mediaFiles: [Int: URL] = [:]) throws -> [IndexedPart] {
        try note.parts.enumerated().map { index, part in
            try Task.checkCancellation()
            return IndexedPart(part: try StoredClipPart(part: part, store: assets, resolvedMediaFile: mediaFiles[index]),
                               search: Self.searchKey(part.text),
                               summary: String(part.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)))
        }
    }

    /// Durable receipt and clip commit share one transaction. A retried
    /// inbox file cannot recreate a clip the user has since deleted.
    public func drainInbox(_ directory: URL, defaultTag: String? = nil) throws -> CaptureInbox.Result {
        try CaptureInbox.drain(directory: directory) { id, read in
            if try hasReceipt(id) { return false }
            let capture = try read()
            var library = NoteLibrary()
            guard library.add(capture.part, title: capture.title, id: id) != nil,
                  let note = library.notes.first else { throw WebCapture.ImportError.empty }
            let parts = try stageParts(note)
            return try transaction {
                guard try !hasReceipt(id) else { return false }
                try insertRecord(id: id, title: note.title, created: note.createdAt, marker: note.marker,
                                 tags: try captureTags(note.tags, defaultTag: defaultTag), parts: parts)
                try execute("INSERT INTO capture_receipts VALUES (?)", [.text(id.uuidString)])
                return true
            }
        }
    }

    // Resolve inside the same transaction: a deleted tag must not be recreated.
    private func captureTags(_ tags: [String], defaultTag: String?) throws -> [String] {
        guard let defaultTag, let existing = try tagDefinition(key: TagColor.key(defaultTag)) else { return tags }
        return Note.normalizedTags(tags + [existing.name])
    }

    private func hasReceipt(_ id: UUID) throws -> Bool {
        try query("SELECT 1 FROM capture_receipts WHERE id=?", [.text(id.uuidString)]) { _ in true }.first ?? false
    }

    public func record(_ id: UUID) throws -> Record? {
        try transaction(begin: "BEGIN") {
            guard let row = try row(id) else { return nil }
            let generation = try query("SELECT generation FROM clips WHERE id = ?", [.text(id.uuidString)]) {
                Int(sqlite3_column_int64($0,0))
            }.first ?? 0
            return Record(row: row, parts: try indexedParts(id).map(\.part), generation: generation)
        }
    }

    /// In-memory Note is the existing renderer DTO, not the V1 storage.
    /// Movie references retain their typed identity and V2 asset hash.
    public func note(_ id: UUID) throws -> Note? {
        guard let record = try record(id) else { return nil }
        let row = record.row
        return Note(id: row.id, title: row.title, createdAt: row.createdAt, tags: row.tags,
                    parts: try record.parts.map { try $0.inlinePart(store: assets) }, marker: row.marker)
    }

    /// A local testing entitlement requires one exact, plain-text clip.
    /// Use the summary index to locate candidates, then verify original bytes;
    /// never mistake a title, webpage, partial match or merged clip for it.
    public func hasLocalProTestClip() throws -> Bool {
        #if CLIP_CLOUDKIT_PRODUCTION
        // Do not query or embed a local-content purchase override in Store builds.
        return false
        #else
        let candidates = try query("""
            SELECT p.payload FROM clip_parts p
            WHERE p.summary = ? AND p.source IS NULL
              AND (SELECT COUNT(*) FROM clip_parts q WHERE q.note_id=p.note_id) = 1
            """, [.text("freecat")]) { try decoder.decode(StoredClipPart.self,from:blob($0,0)) }
        for part in candidates {
            guard part.html == nil, part.htmlSegments == nil, part.image == nil,
                  part.mediaFile == nil, part.sourceURL == nil, part.text.byteCount == 7 else { continue }
            if try assets.data(for:part.text) == Data("freecat".utf8) { return true }
        }
        return false
        #endif
    }

    /// Metadata edits never decode or write content blobs. The generation
    /// guard protects against other local windows editing the same clip.
    @discardableResult public func edit(_ id: UUID, expectedGeneration: Int,
                                        title: String, tags: [String], marker: ClipMarker?,
                                        colors: [String: TagColor] = [:], existingTagsOnly: Bool = false) throws -> Bool {
        try transaction {
            guard try generation(id) == expectedGeneration else { return false }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let old = try row(id)
            guard let old else { return false }
            let name = trimmed.isEmpty ? old.title : trimmed
            let normalized = Note.normalizedTags(tags)
            if existingTagsOnly {
                for tag in normalized {
                    guard try tagDefinition(key: TagColor.key(tag)) != nil else { return false }
                }
            }
            let changed = name != old.title || normalized != old.tags || marker != old.marker
            if changed {
                try execute("UPDATE clips SET title=?, title_search=?, marker=?, generation=generation+1 WHERE id=?",
                            [.text(name), .text(Self.searchKey(name)), try marker.map { .blob(try encoder.encode($0)) } ?? .null, .text(id.uuidString)])
                let removed = Set(old.tags.map(TagColor.key)).subtracting(normalized.map(TagColor.key))
                for key in removed {
                    try execute("INSERT OR IGNORE INTO tag_suggestion_dismissals VALUES (?,?)", [.text(id.uuidString),.text(key)])
                }
                try replaceTags(id, normalized)
            }
            for (name,color) in colors {
                let key = TagColor.key(name)
                guard !key.isEmpty else { continue }
                try execute("INSERT OR REPLACE INTO tag_colors VALUES (?,?)", [.text(key), .blob(try encoder.encode(color))])
            }
            return true
        }
    }

    public func dismissedSuggestions(for id: UUID) throws -> Set<String> {
        Set(try query("SELECT key FROM tag_suggestion_dismissals WHERE note_id=?", [.text(id.uuidString)]) { string($0,0) })
    }

    @discardableResult public func dismissTagSuggestion(_ tag: String, for id: UUID) throws -> Bool {
        let key = TagColor.key(tag)
        guard !key.isEmpty else { return false }
        return try transaction {
            guard try generation(id) != nil else { return false }
            try execute("INSERT OR IGNORE INTO tag_suggestion_dismissals VALUES (?,?)", [.text(id.uuidString),.text(key)])
            return true
        }
    }

    /// Only an explicit acceptance creates a global tag; existing colors win.
    @discardableResult public func acceptTagSuggestion(_ tag: String, for id: UUID, color: TagColor) throws -> Bool {
        let name = tag.trimmingCharacters(in:.whitespacesAndNewlines), key = TagColor.key(name)
        guard !key.isEmpty else { return false }
        return try transaction {
            guard let current = try row(id), !(try dismissedSuggestions(for:id)).contains(key) else { return false }
            if try tagDefinition(key:key) == nil {
                _ = try ensureTag(name)
                try execute("INSERT OR IGNORE INTO tag_colors VALUES (?,?)", [.text(key),.blob(try encoder.encode(color))])
            }
            let tags = Note.normalizedTags(current.tags + [name])
            if tags != current.tags {
                try replaceTags(id,tags)
                try execute("UPDATE clips SET generation=generation+1 WHERE id=?", [.text(id.uuidString)])
            }
            return true
        }
    }

    public func appendTag(_ tag: String, to id: UUID, existingOnly: Bool = false) throws -> Bool {
        try transaction {
            if existingOnly {
                guard try tagDefinition(key: TagColor.key(tag)) != nil else { return false }
            }
            guard let current = try row(id) else { return false }
            let tags = Note.normalizedTags(current.tags + [tag])
            if tags != current.tags {
                try replaceTags(id,tags)
                try execute("UPDATE clips SET generation=generation+1 WHERE id=?", [.text(id.uuidString)])
            }
            return true
        }
    }

    public func insertParts(from source: UUID, into target: UUID, expectedGeneration: Int, at index: Int) throws -> Bool {
        try transaction {
            guard source != target, try generation(target) == expectedGeneration,
                  let sourceRow = try row(source), let targetRow = try row(target) else { return false }
            var parts = try indexedParts(target)
            let incoming = try indexedParts(source)
            guard (0...parts.count).contains(index), !incoming.isEmpty else { return false }
            parts.insert(contentsOf: incoming, at: index)
            try replaceParts(target,parts)
            try replaceTags(target,targetRow.tags + sourceRow.tags)
            return true
        }
    }

    public func delete(_ ids: Set<UUID>) throws {
        try transaction {
            for id in ids {
                try Task.checkCancellation()
                if try generation(id) != nil {
                    try execute("INSERT OR IGNORE INTO cloud_local_deletions VALUES (?)",[.text(id.uuidString)])
                }
                try execute("DELETE FROM clips WHERE id=?", [.text(id.uuidString)])
            }
        }
    }

    /// Merge only references. No asset file is opened and all source clips
    /// remain intact. Reject a stale selection rather than partially merge.
    public func merge(_ ids: Set<UUID>, title: String? = nil) throws -> UUID? {
        try transaction {
            guard ids.count >= 2 else { return nil }
            let rows = try ids.compactMap(row).sorted {
                $0.createdAt == $1.createdAt ? $0.id.uuidString > $1.id.uuidString : $0.createdAt < $1.createdAt
            }
            guard rows.count == ids.count else { return nil }
            let parts = try rows.flatMap { try indexedParts($0.id) }
            let id = UUID()
            try insertRecord(id: id, title: title ?? "Merged note (\(rows.count))", created: Date(),
                             marker: nil, tags: rows.flatMap(\.tags), parts: parts)
            return id
        }
    }

    /// Rearranging existing parts only updates reference rows.
    public func movePart(_ id: UUID, expectedGeneration: Int, from source: Int, to gap: Int) throws -> Bool {
        try transaction {
            guard try generation(id) == expectedGeneration else { return false }
            var parts = try indexedParts(id)
            guard parts.indices.contains(source), (0...parts.count).contains(gap),
                  gap != source, gap != source + 1 else { return false }
            let part = parts.remove(at: source)
            parts.insert(part, at: gap > source ? gap - 1 : gap)
            try replaceParts(id, parts)
            return true
        }
    }

    public func removePart(_ id: UUID, expectedGeneration: Int, at index: Int) throws -> Bool {
        try transaction {
            guard try generation(id) == expectedGeneration else { return false }
            var parts = try indexedParts(id)
            guard parts.count > 1, parts.indices.contains(index) else { return false }
            parts.remove(at: index)
            try replaceParts(id, parts)
            return true
        }
    }

    public func page(query text: String = "", filter: TagFilter = .all, after: Row? = nil, limit: Int = 40) throws -> [Row] {
        try readPage(query: text, filter: filter, after: after, limit: limit).rows
    }

    public func readPage(query text: String = "", filter: TagFilter = .all, after: Row? = nil, limit: Int = 40) throws -> Page {
        try transaction(begin: "BEGIN") {
            var (condition,args) = predicate(text,filter)
            // Search first page and exact total in one statement: the window
            // counts matches before LIMIT, avoiding a second full-text scan.
            if !text.isEmpty, after == nil {
                args.append(.integer(max(1,min(limit,100))))
                let matches = try query("SELECT c.id,COUNT(*) OVER () FROM clips c" + condition +
                    " ORDER BY c.created DESC,c.id ASC LIMIT ?",args) {
                    (try uuid($0,0),Int(sqlite3_column_int64($0,1)))
                }
                return Page(rows:try matches.map(\.0).compactMap(row),total:matches.first?.1 ?? 0)
            }
            let total = after == nil ? try count(where: condition,args: args) : nil
            if let after {
                let time = after.createdAt.timeIntervalSinceReferenceDate
                condition += " AND (c.created < ? OR (c.created = ? AND c.id > ?))"
                args += [.real(time),.real(time),.text(after.id.uuidString)]
            }
            args.append(.integer(max(1,min(limit,100))))
            let ids = try query("SELECT c.id FROM clips c" + condition + " ORDER BY c.created DESC,c.id ASC LIMIT ?",args) { try uuid($0,0) }
            return Page(rows:try ids.compactMap(row),total:total)
        }
    }

    private func predicate(_ text: String, _ filter: TagFilter) -> (String,[Value]) {
        var sql = " WHERE 1=1"
        var args: [Value] = []
        if !text.isEmpty {
            let key = Value.text(Self.searchKey(text))
            // Set-based matching scans each normalized search field once.
            // IN deduplicates IDs even if multiple fields or parts match.
            // Keep literal instr semantics (including CJK and punctuation).
            sql += """
                 AND c.id IN (
                    SELECT id FROM clips WHERE instr(title_search,?)>0
                    UNION ALL SELECT note_id FROM clip_parts WHERE instr(search,?)>0
                    UNION ALL SELECT note_id FROM clip_tags WHERE instr(key,?)>0
                 )
                """
            args += [key,key,key]
        }
        switch filter {
        case .all: break
        case .untagged: sql += " AND NOT EXISTS(SELECT 1 FROM clip_tags t WHERE t.note_id=c.id)"
        case .tag(let name):
            sql += " AND EXISTS(SELECT 1 FROM clip_tags t WHERE t.note_id=c.id AND t.key=?)"
            args.append(.text(TagColor.key(name)))
        }
        return (sql,args)
    }

    private func count(where condition: String, args: [Value]) throws -> Int {
        try query("SELECT COUNT(*) FROM clips c" + condition,args) { Int(sqlite3_column_int64($0,0)) }.first ?? 0
    }

    public func matchesFilter(_ filter: TagFilter, note id: UUID) throws -> Bool {
        let (condition,args) = predicate("",filter)
        return try query("SELECT 1 FROM clips c" + condition + " AND c.id=?",args + [.text(id.uuidString)]) { _ in true }.first ?? false
    }

    public func metadata() throws -> Metadata {
        try transaction(begin: "BEGIN") {
            let (all,args) = predicate("",.all)
            let (untagged,untaggedArgs) = predicate("",.untagged)
            let definitions = try tagDefinitions()
            let tags = Dictionary(uniqueKeysWithValues: definitions.map { ($0.name, $0.clipCount) })
            return Metadata(totalCount:try count(where:all,args:args),untaggedCount:try count(where:untagged,args:untaggedArgs),
                            tagCounts:tags,colors:try colors(),tagDefinitions:definitions)
        }
    }

    private func decodeTag(_ cursor: OpaquePointer) throws -> TagDefinition {
        guard let id = UUID(uuidString: string(cursor,0)) else {
            throw Error(errorDescription: "Invalid tag identity.")
        }
        let color: TagColor = sqlite3_column_type(cursor,2) == SQLITE_NULL ? .gray :
            try decoder.decode(TagColor.self, from: blob(cursor,2))
        return TagDefinition(id:id, name:string(cursor,1), color:color, clipCount:Int(sqlite3_column_int64(cursor,3)))
    }

    private static let tagSelect = """
        SELECT d.id,d.name,c.payload,(SELECT COUNT(DISTINCT t.note_id) FROM clip_tags t WHERE t.key=d.key)
        FROM tag_definitions d LEFT JOIN tag_colors c ON c.key=d.key
        """

    public func tagDefinitions() throws -> [TagDefinition] {
        try query(Self.tagSelect + " ORDER BY d.key") { try decodeTag($0) }
    }

    private func tagDefinition(key: String) throws -> TagDefinition? {
        try query(Self.tagSelect + " WHERE d.key=?", [.text(key)]) { try decodeTag($0) }.first
    }

    /// All clip insertion/import/merge paths register the canonical local tag.
    private func ensureTag(_ name: String) throws -> String {
        let key = TagColor.key(name)
        if let existing = try tagDefinition(key:key) { return existing.name }
        if let maximumCustomTags, try tagDefinitions().count >= maximumCustomTags {
            throw ClipPurchasePolicy.LimitError.customTagLimit
        }
        try execute("INSERT INTO tag_definitions VALUES (?,?,?)", [.text(UUID().uuidString),.text(key),.text(name)])
        return name
    }

    @discardableResult public func createTag(name: String, color: TagColor) throws -> Bool {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let key = TagColor.key(trimmed)
        guard !key.isEmpty else { return false }
        return try transaction {
            guard try tagDefinition(key:key) == nil else { return false }
            _ = try ensureTag(trimmed)
            try execute("INSERT OR REPLACE INTO tag_colors VALUES (?,?)", [.text(key),.blob(try encoder.encode(color))])
            return true
        }
    }

    /// Rename and color changes are global and atomic. A duplicate normalized
    /// name is rejected rather than silently merging two user-defined tags.
    @discardableResult public func updateTag(_ expected: TagDefinition, name: String, color: TagColor) throws -> Bool {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let oldKey = TagColor.key(expected.name), key = TagColor.key(trimmed)
        guard !key.isEmpty else { return false }
        return try transaction {
            guard let current = try tagDefinition(key:oldKey),
                  current.id == expected.id, current.name == expected.name, current.color == expected.color else { return false }
            if key != oldKey, try tagDefinition(key:key) != nil { return false }
            if trimmed != current.name {
                try execute("UPDATE clips SET generation=generation+1 WHERE id IN (SELECT note_id FROM clip_tags WHERE key=?)", [.text(oldKey)])
                try execute("UPDATE clip_tags SET key=?,name=? WHERE key=?", [.text(key),.text(trimmed),.text(oldKey)])
                try execute("UPDATE tag_definitions SET key=?,name=? WHERE id=?", [.text(key),.text(trimmed),.text(current.id.uuidString)])
                if oldKey != key { try execute("DELETE FROM tag_colors WHERE key=?", [.text(oldKey)]) }
            }
            try execute("INSERT OR REPLACE INTO tag_colors VALUES (?,?)", [.text(key),.blob(try encoder.encode(color))])
            return true
        }
    }

    /// Delete the tag and its associations, not any clip or stored asset.
    @discardableResult public func deleteTag(_ expected: TagDefinition) throws -> Bool {
        let key = TagColor.key(expected.name)
        return try transaction {
            guard let current = try tagDefinition(key:key), current == expected else { return false }
            try execute("UPDATE clips SET generation=generation+1 WHERE id IN (SELECT note_id FROM clip_tags WHERE key=?)", [.text(key)])
            try execute("INSERT OR IGNORE INTO tag_suggestion_dismissals SELECT note_id,key FROM clip_tags WHERE key=?", [.text(key)])
            try execute("DELETE FROM clip_tags WHERE key=?", [.text(key)])
            try execute("DELETE FROM tag_colors WHERE key=?", [.text(key)])
            try execute("DELETE FROM tag_definitions WHERE id=?", [.text(expected.id.uuidString)])
            return true
        }
    }

    /// Compare-and-apply within a single transaction. The remote catalog may
    /// rename/remove associations but never removes a clip or content asset.
    public func applyTagCatalog(expected: [TagCatalogSnapshot.Entry], next: TagCatalogSnapshot, account: SyncAccount) throws -> Bool {
        try next.validate()
        return try transaction {
            guard try activeCloudAccount() == account else { return false }
            let current = try tagDefinitions().map { TagCatalogSnapshot.Entry(id:$0.id,name:$0.name,color:$0.color) }
            guard Set(current.map(\.id)) == Set(expected.map(\.id)),
                  current.sorted(by: { $0.id.uuidString < $1.id.uuidString }) == expected.sorted(by: { $0.id.uuidString < $1.id.uuidString }) else { return false }
            let byID = Dictionary(uniqueKeysWithValues:next.entries.map { ($0.id,$0) })
            let byKey = Dictionary(uniqueKeysWithValues:next.entries.map { (TagColor.key($0.name),$0) })
            // Rewrite each original association independently to handle renames
            // and same-name ID adoption without intermediate name collisions.
            for old in current {
                let key = TagColor.key(old.name)
                let target = byID[old.id] ?? byKey[key]
                guard target?.name != old.name else { continue }
                let rows = try query("SELECT note_id,position FROM clip_tags WHERE key=?", [.text(key)]) {
                    (string($0,0), Int(sqlite3_column_int64($0,1)))
                }
                // Association rows are selected from original names; a rename
                // into another existing local name is rejected before any write.
                if let target, TagColor.key(target.name) != key,
                   current.contains(where: { $0.id != old.id && TagColor.key($0.name) == TagColor.key(target.name) }) {
                    throw TagCatalogSnapshot.Failure.conflict
                }
                for (note,position) in rows {
                    try execute("UPDATE clips SET generation=generation+1 WHERE id=?", [.text(note)])
                    if let target {
                        try execute("UPDATE clip_tags SET key=?,name=? WHERE note_id=? AND position=?", [.text(TagColor.key(target.name)),.text(target.name),.text(note),.integer(position)])
                    } else {
                        try execute("DELETE FROM clip_tags WHERE note_id=? AND position=?", [.text(note),.integer(position)])
                    }
                }
            }
            for old in current { try execute("DELETE FROM tag_colors WHERE key=?", [.text(TagColor.key(old.name))]) }
            try execute("DELETE FROM tag_definitions")
            for entry in next.entries {
                let key = TagColor.key(entry.name)
                try execute("INSERT INTO tag_definitions VALUES (?,?,?)", [.text(entry.id.uuidString),.text(key),.text(entry.name)])
                try execute("INSERT OR REPLACE INTO tag_colors VALUES (?,?)", [.text(key),.blob(try encoder.encode(entry.color))])
            }
            return true
        }
    }

    public func colors() throws -> [String: TagColor] {
        try query("SELECT key,payload FROM tag_colors") {
            (string($0,0),try decoder.decode(TagColor.self,from:blob($0,1)))
        }.reduce(into: [:]) { $0[$1.0] = $1.1 }
    }

    public func usage() throws -> Usage {
        try transaction(begin: "BEGIN") {
            let clips = try query("SELECT COUNT(*) FROM clips") { Int(sqlite3_column_int64($0,0)) }.first ?? 0
            let live = try query("SELECT COUNT(*),COALESCE(SUM(byte_count),0) FROM assets a WHERE EXISTS(SELECT 1 FROM part_assets p WHERE p.hash=a.hash)") {
                (Int(sqlite3_column_int64($0,0)), sqlite3_column_int64($0,1))
            }.first ?? (0,0)
            let retained = try query("SELECT COALESCE(SUM(byte_count),0) FROM assets a WHERE NOT EXISTS(SELECT 1 FROM part_assets p WHERE p.hash=a.hash)") {
                sqlite3_column_int64($0,0)
            }.first ?? 0
            return Usage(clips: clips, referencedAssets: live.0, referencedBytes: live.1, retainedUnreferencedBytes: retained)
        }
    }

    // Explicit cloud intents are independent of ordinary local writes.
    // Cancellation is safe only before a durable dispatch reservation.
    // Account is part of every lookup and mutation.
    private func accountKey(_ account: SyncAccount) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(account)
    }

    public func enqueueCloudPublish(account: SyncAccount, clipID: UUID,
                                    expectedGeneration: Int, expectedVersion: UUID?,
                                    explicitlyRestore: Bool = false) throws -> ClipCloudIntent {
        try transaction {
            guard let row = try row(clipID), try generation(clipID) == expectedGeneration else {
                throw ClipCloudQueueError.staleLocalClip
            }
            let record = Record(row:row,parts:try indexedParts(clipID).map(\.part),generation:expectedGeneration)
            let item = ClipCloudIntent(account:account,clipID:clipID,kind:.publish,
                                       expectedVersion:expectedVersion,payload:ClipCloudPayload(record:record),
                                       explicitlyRestore:explicitlyRestore)
            try saveCloudIntent(item)
            return item
        }
    }

    public func enqueueCloudRemoval(account: SyncAccount, clipID: UUID,
                                    expectedVersion: UUID, delete: Bool = false) throws -> ClipCloudIntent {
        try transaction {
            let item = ClipCloudIntent(account:account,clipID:clipID,kind:delete ? .delete : .withdraw,
                                       expectedVersion:expectedVersion,payload:nil,explicitlyRestore:false)
            try saveCloudIntent(item)
            return item
        }
    }

    private func saveCloudIntent(_ item: ClipCloudIntent) throws {
        let key = try accountKey(item.account)
        guard try query("SELECT 1 FROM cloud_intents WHERE account=? AND clip_id=?",
                        [.blob(key),.text(item.clipID.uuidString)],row:{ _ in true }).isEmpty else {
            throw ClipCloudQueueError.pendingIntentExists
        }
        try execute("INSERT INTO cloud_intents(id,account,clip_id,payload) VALUES (?,?,?,?)",
                    [.text(item.id.uuidString),.blob(key),.text(item.clipID.uuidString),.blob(try encoder.encode(item))])
        for ref in item.payload?.assets ?? [] {
            let count = try query("SELECT byte_count FROM assets WHERE hash=?", [.text(ref.sha256)]) {
                sqlite3_column_int64($0,0)
            }.first
            guard count == ref.byteCount else { throw ClipCloudQueueError.invalidReferenceIndex }
            try execute("INSERT INTO cloud_intent_assets VALUES (?,?)",[.text(item.id.uuidString),.text(ref.sha256)])
        }
    }

    public func pendingCloudIntents(account: SyncAccount, limit: Int = 40) throws -> [ClipCloudIntent] {
        let key = try accountKey(account)
        return try query("SELECT id,clip_id,payload FROM cloud_intents WHERE account=? ORDER BY rowid LIMIT ?",
                         [.blob(key),.integer(max(1,min(limit,100)))]) {
            let item = try decoder.decode(ClipCloudIntent.self,from:blob($0,2))
            guard item.account == account, item.id == (try uuid($0,0)), item.clipID == (try uuid($0,1)),
                  item.isValid else { throw ClipCloudQueueError.invalidReferenceIndex }
            return item
        }
    }

    public struct CloudQueueRow: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let clipID: UUID
        public let kind: ClipCloudIntent.Kind
        public let title: String?
        public let localExists: Bool
        public let state: ClipCloudLocalState
    }

    /// Include operations whose clip no longer exists. Read all fields under
    /// one SQLite snapshot; never infer that missing content cancels a task.
    public func cloudQueue(account: SyncAccount, limit: Int = 40) throws -> [CloudQueueRow] {
        try transaction(begin:"BEGIN") {
            try requireActiveCloudAccount(account)
            return try pendingCloudIntents(account:account,limit:limit).map { item in
                try cloudQueueRow(item)
            }
        }
    }

    private func cloudQueueRow(_ item: ClipCloudIntent) throws -> CloudQueueRow {
        let current = try currentCloudPayload(item.clipID)
        let state: ClipCloudLocalState
        if try hasCloudDispatch(item.id) { state = .reconciliationRequired(item.id) }
        else if item.kind == .publish, current != item.payload { state = .stalePending(item.id) }
        else { state = .pending(item.id) }
        return .init(id:item.id,clipID:item.clipID,kind:item.kind,
                     title:item.payload?.title ?? current?.title,localExists:current != nil,state:state)
    }

    public func cloudQueueItem(account: SyncAccount, id: UUID) throws -> CloudQueueRow? {
        try transaction(begin:"BEGIN") {
            try requireActiveCloudAccount(account)
            guard let item = try cloudIntent(account:account,id:id) else { return nil }
            return try cloudQueueRow(item)
        }
    }

    /// Cancellation for the exact displayed undispatched operation. This
    /// must not implicitly turn into remote fencing if dispatch raced.
    public func cancelConfirmedUndispatchedCloudIntent(account: SyncAccount, expected: CloudQueueRow) throws -> Bool {
        try transaction {
            try requireActiveCloudAccount(account)
            guard let item = try cloudIntent(account:account,id:expected.id),
                  try cloudQueueRow(item) == expected else { throw ClipCloudQueueError.staleLocalClip }
            guard try !hasCloudDispatch(item.id) else { throw ClipCloudQueueError.reconciliationRequired }
            try execute("DELETE FROM cloud_intents WHERE account=? AND id=?",
                        [.blob(try accountKey(account)),.text(item.id.uuidString)])
            return true
        }
    }

    @discardableResult public func cancelUndispatchedCloudIntent(account: SyncAccount, id: UUID) throws -> Bool {
        try transaction {
            let key = try accountKey(account)
            guard try !query("SELECT 1 FROM cloud_intents WHERE account=? AND id=?",
                             [.blob(key),.text(id.uuidString)],row:{ _ in true }).isEmpty else { return false }
            guard try !hasCloudDispatch(id) else { throw ClipCloudQueueError.reconciliationRequired }
            try execute("DELETE FROM cloud_intents WHERE account=? AND id=?",[.blob(key),.text(id.uuidString)])
            return true
        }
    }

    public struct CleanupResult: Equatable, Sendable {
        public let removedAssets: Int
        public let removedBytes: Int64
    }

    /// Only before opening the app's long-lived repository. Never delete while
    /// another repository (including a reader or staging writer) is active.
    /// This deliberately does not scan/delete unknown or unregistered files.
    public static func reclaimUnusedAssets(root: URL) throws -> CleanupResult {
        let db = try ClipLocalRepository(root:root,create:false,exclusive:true)
        return try db.reclaimRegisteredAssets()
    }

    private func reclaimRegisteredAssets() throws -> CleanupResult {
        try transaction {
            // Maintenance may precede first open of an older V2 database.
            // Once the queue exists, validate its pin index before unlinking.
            let hasQueue = try !query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='cloud_intents'",row:{ _ in true }).isEmpty
            let hasPins = try !query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='cloud_intent_assets'",row:{ _ in true }).isEmpty
            guard hasQueue == hasPins else { throw ClipCloudQueueError.invalidReferenceIndex }
            let pinGuard = hasQueue ? " AND NOT EXISTS(SELECT 1 FROM cloud_intent_assets q WHERE q.hash=assets.hash)" : ""
            if hasQueue {
                let _: [Void] = try query("SELECT id,account,clip_id,payload FROM cloud_intents") { cursor in
                    try Task.checkCancellation()
                    let item = try decoder.decode(ClipCloudIntent.self,from:blob(cursor,3))
                    guard item.isValid, item.id == (try uuid(cursor,0)), item.clipID == (try uuid(cursor,2)),
                          try accountKey(item.account) == blob(cursor,1) else { throw ClipCloudQueueError.invalidReferenceIndex }
                    let refs = try query("SELECT a.hash,a.byte_count FROM cloud_intent_assets q JOIN assets a ON a.hash=q.hash WHERE q.intent_id=?",
                                         [.text(item.id.uuidString)]) {
                        ClipAssetReference(sha256:string($0,0),byteCount:sqlite3_column_int64($0,1))
                    }
                    guard Set(refs) == (item.payload?.assets ?? []) else { throw ClipCloudQueueError.invalidReferenceIndex }
                }
            }
            let candidates = try query("SELECT hash,byte_count FROM assets WHERE NOT EXISTS(SELECT 1 FROM part_assets p WHERE p.hash=assets.hash)" + pinGuard) {
                ClipAssetReference(sha256:string($0,0),byteCount:sqlite3_column_int64($0,1))
            }
            guard !candidates.isEmpty else { return CleanupResult(removedAssets:0,removedBytes:0) }
            // Cross-check the actual stored envelopes against the reference
            // index before unlinking anything. Any inconsistency fails closed.
            let violations = try query("PRAGMA foreign_key_check") { _ in true }
            guard violations.isEmpty else { throw Error(errorDescription:"Invalid V2 reference index.") }
            let _: [Void] = try query("SELECT note_id,position,payload FROM clip_parts") { cursor in
                try Task.checkCancellation()
                let part = try decoder.decode(StoredClipPart.self,from:blob(cursor,2))
                let refs = try query("""
                    SELECT a.hash,a.byte_count FROM part_assets p JOIN assets a ON a.hash=p.hash
                    WHERE p.note_id=? AND p.position=?
                    """,[.text(string(cursor,0)),.integer(Int(sqlite3_column_int64(cursor,1)))]) {
                    ClipAssetReference(sha256:string($0,0),byteCount:sqlite3_column_int64($0,1))
                }
                guard Set(refs) == part.assets else { throw Error(errorDescription:"V2 asset references disagree.") }
            }
            var removed = 0
            var bytes: Int64 = 0
            for ref in candidates {
                try Task.checkCancellation()
                // File first, row second. A crash can leave a registered
                // unreferenced missing file; retry handles that safely.
                if try assets.removeUnreferencedFile(ref) {
                    removed += 1
                    bytes += ref.byteCount
                }
                try execute("DELETE FROM assets WHERE hash=? AND NOT EXISTS(SELECT 1 FROM part_assets WHERE hash=?)" + pinGuard,
                            [.text(ref.sha256),.text(ref.sha256)])
            }
            return CleanupResult(removedAssets:removed,removedBytes:bytes)
        }
    }

    private func generation(_ id: UUID) throws -> Int? {
        try query("SELECT generation FROM clips WHERE id=?", [.text(id.uuidString)]) {
            Int(sqlite3_column_int64($0,0))
        }.first
    }

    private func row(_ id: UUID) throws -> Row? {
        try query("""
            SELECT c.title,c.created,c.marker,
              (SELECT summary FROM clip_parts WHERE note_id=c.id ORDER BY position LIMIT 1),
              (SELECT source FROM clip_parts WHERE note_id=c.id ORDER BY position LIMIT 1)
            FROM clips c WHERE c.id=?
            """, [.text(id.uuidString)]) { cursor in
            let marker: ClipMarker? = sqlite3_column_type(cursor,2) == SQLITE_NULL ? nil : try decoder.decode(ClipMarker.self,from:blob(cursor,2))
            let tags = try query("SELECT name FROM clip_tags WHERE note_id=? ORDER BY position",[.text(id.uuidString)]) { string($0,0) }
            return Row(id: id, title: string(cursor,0), createdAt: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(cursor,1)),
                       summary: string(cursor,3), sourceURL: optionalString(cursor,4), tags: tags, marker: marker)
        }.first
    }

    private func indexedParts(_ id: UUID) throws -> [IndexedPart] {
        try query("SELECT payload,search,summary FROM clip_parts WHERE note_id=? ORDER BY position",[.text(id.uuidString)]) {
            IndexedPart(part: try decoder.decode(StoredClipPart.self,from:blob($0,0)), search: string($0,1), summary: string($0,2))
        }
    }

    private func insertRecord(id: UUID, title: String, created: Date, marker: ClipMarker?, tags: [String], parts: [IndexedPart]) throws {
        // Every new row (capture/import/merge/cloud copy) goes through this
        // function inside BEGIN IMMEDIATE. Count actual unfiltered local rows,
        // not a UI snapshot, so simultaneous writers cannot exceed the limit.
        if let maximumLocalClips, try count(where: "", args: []) >= maximumLocalClips {
            throw ClipPurchasePolicy.LimitError.localClipLimit
        }
        try execute("INSERT INTO clips VALUES (?,?,?,?,?,0)",
                    [.text(id.uuidString),.text(title),.text(Self.searchKey(title)),.real(created.timeIntervalSinceReferenceDate),
                     try marker.map { .blob(try encoder.encode($0)) } ?? .null])
        try replaceTags(id,tags)
        try insertParts(id,parts)
    }

    private func replaceTags(_ id: UUID, _ tags: [String]) throws {
        try execute("DELETE FROM clip_tags WHERE note_id=?", [.text(id.uuidString)])
        for (position,tag) in Note.normalizedTags(tags).enumerated() {
            let canonical = try ensureTag(tag)
            try execute("INSERT INTO clip_tags VALUES (?,?,?,?)", [.text(id.uuidString),.integer(position),.text(TagColor.key(canonical)),.text(canonical)])
        }
    }

    private func replaceParts(_ id: UUID, _ parts: [IndexedPart]) throws {
        try execute("DELETE FROM clip_parts WHERE note_id=?", [.text(id.uuidString)])
        try insertParts(id,parts)
        try execute("UPDATE clips SET generation=generation+1 WHERE id=?", [.text(id.uuidString)])
    }

    private func insertParts(_ id: UUID, _ parts: [IndexedPart]) throws {
        for (position,value) in parts.enumerated() {
            try Task.checkCancellation()
            try execute("INSERT INTO clip_parts VALUES (?,?,?,?,?,?)",
                        [.text(id.uuidString),.integer(position),.blob(try encoder.encode(value.part)),.text(value.search),.text(value.summary),
                         value.part.sourceURL.map(Value.text) ?? .null])
            for ref in value.part.assets {
                guard let bytes = Int(exactly: ref.byteCount), bytes >= 0 else { throw Error(errorDescription: "Invalid asset length.") }
                try execute("INSERT OR IGNORE INTO assets VALUES (?,?)", [.text(ref.sha256),.integer(bytes)])
                let known = try query("SELECT byte_count FROM assets WHERE hash=?", [.text(ref.sha256)]) { sqlite3_column_int64($0,0) }.first
                guard known == ref.byteCount else { throw Error(errorDescription: "Asset identity collision.") }
                try execute("INSERT INTO part_assets VALUES (?,?,?)",[.text(id.uuidString),.integer(position),.text(ref.sha256)])
            }
        }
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


extension ClipLocalRepository {
    /// Explicit local authorization only. nil pauses all dispatch; switching
    /// accounts never discards another account's outstanding operations.
    /// Future transport must independently verify its actual CloudKit identity.
    public func setActiveCloudAccount(_ account: SyncAccount?) throws {
        try transaction {
            if let account {
                try execute("INSERT OR REPLACE INTO cloud_active_account VALUES (1,?)",[.blob(try accountKey(account))])
            } else {
                try execute("DELETE FROM cloud_active_account WHERE singleton=1")
            }
        }
    }

    public func activeCloudAccount() throws -> SyncAccount? {
        try query("SELECT account FROM cloud_active_account WHERE singleton=1") {
            try decoder.decode(SyncAccount.self,from:blob($0,0))
        }.first
    }

    private func requireActiveCloudAccount(_ account: SyncAccount) throws {
        guard try activeCloudAccount() == account else { throw ClipCloudQueueError.inactiveAccount }
    }

    private func cloudIntent(account: SyncAccount, id: UUID) throws -> ClipCloudIntent? {
        try query("SELECT clip_id,payload FROM cloud_intents WHERE account=? AND id=?",
                  [.blob(try accountKey(account)),.text(id.uuidString)]) {
            let item = try decoder.decode(ClipCloudIntent.self,from:blob($0,1))
            guard item.account == account, item.id == id, item.clipID == (try uuid($0,0)),
                  item.isValid else { throw ClipCloudQueueError.invalidReferenceIndex }
            return item
        }.first
    }

    /// Read one account-scoped intent, including a reserved intent that
    /// may be outside the first page of the pending queue.
    func dispatchIntent(account: SyncAccount, id: UUID) throws -> ClipCloudIntent {
        try transaction(begin:"BEGIN") {
            try requireActiveCloudAccount(account)
            guard let item = try cloudIntent(account:account,id:id) else { throw ClipCloudQueueError.missingIntent }
            return item
        }
    }

    func requireReservedCloudDispatch(account: SyncAccount, id: UUID) throws {
        try transaction(begin:"BEGIN") {
            try requireActiveCloudAccount(account)
            guard try cloudIntent(account:account,id:id) != nil else { throw ClipCloudQueueError.missingIntent }
            guard try hasCloudDispatch(id) else { throw ClipCloudQueueError.notDispatched }
        }
    }

    private func hasCloudDispatch(_ id: UUID) throws -> Bool {
        try !query("SELECT 1 FROM cloud_dispatches WHERE intent_id=?",[.text(id.uuidString)],row:{ _ in true }).isEmpty
    }

    private func currentCloudPayload(_ id: UUID) throws -> ClipCloudPayload? {
        guard let row = try row(id), let generation = try generation(id) else { return nil }
        return ClipCloudPayload(record:.init(row:row,parts:try indexedParts(id).map(\.part),generation:generation))
    }

    /// One atomic point of no return: verify the active account, fresh local
    /// snapshot and manifest plan, then persist the dispatch reservation before
    /// returning it. A crash after reservation is ambiguous, not retryable.
    /// No network IO. The transport must enforce server CAS and validate identity.
    public func reserveCloudDispatch(account: SyncAccount, id: UUID,
                                     manifest: ClipCloudManifest) throws -> ClipCloudPlanner.Plan {
        try transaction {
            try requireActiveCloudAccount(account)
            guard let item = try cloudIntent(account:account,id:id) else { throw ClipCloudQueueError.missingIntent }
            guard try !hasCloudDispatch(id) else { throw ClipCloudQueueError.reconciliationRequired }
            if item.kind == .publish {
                guard try currentCloudPayload(item.clipID) == item.payload else { throw ClipCloudQueueError.staleLocalClip }
            }
            let refs = try query("SELECT a.hash,a.byte_count FROM cloud_intent_assets q JOIN assets a ON a.hash=q.hash WHERE q.intent_id=?",
                                 [.text(id.uuidString)]) {
                ClipAssetReference(sha256:string($0,0),byteCount:sqlite3_column_int64($0,1))
            }
            guard Set(refs) == (item.payload?.assets ?? []) else { throw ClipCloudQueueError.invalidReferenceIndex }
            let plan = try item.plan(in:manifest)
            try execute("INSERT INTO cloud_dispatches VALUES (?,?)",[.text(id.uuidString),.text(plan.expectedGeneration.uuidString)])
            return plan
        }
    }

    /// Accept only a remotely confirmed entry with the exact immutable intent
    /// token, disposition and payload. The caller must supply a freshly verified
    /// server manifest, not an optimistic local plan. An absent or different
    /// remote entry proves nothing about an outstanding network request.
    /// Commit acknowledgement and release pins atomically.
    @discardableResult public func acknowledgeCloudDispatch(account: SyncAccount, id: UUID,
                                                             confirmed manifest: ClipCloudManifest) throws -> Bool {
        try transaction {
            try requireActiveCloudAccount(account)
            guard manifest.account == account else { throw ClipCloudPlanningError.wrongAccount }
            guard let item = try cloudIntent(account:account,id:id) else { return false }
            guard try hasCloudDispatch(id) else { throw ClipCloudQueueError.notDispatched }
            let disposition: ClipCloudDisposition
            switch item.kind {
            case .publish: disposition = .synchronized
            case .withdraw: disposition = .withdrawn
            case .delete: disposition = .deleted
            }
            let expected = ClipCloudEntry(id:item.clipID,version:id,disposition:disposition,payload:item.payload)
            guard manifest.entries[item.clipID] == expected else { throw ClipCloudQueueError.reconciliationRequired }
            for ref in expected.payload?.assets ?? [] {
                guard manifest.inventory[ref.sha256] == ref else { throw ClipCloudQueueError.invalidReferenceIndex }
            }
            try execute("INSERT OR REPLACE INTO cloud_acknowledged VALUES (?,?,?)",
                        [.blob(try accountKey(account)),.text(item.clipID.uuidString),.blob(try encoder.encode(expected))])
            try execute("DELETE FROM cloud_intents WHERE id=?",[.text(id.uuidString)])
            return true
        }
    }

    /// A caller-verified, durable server fence is the only negative proof
    /// accepted here. Unknown/absent entries cannot release a reservation.
    /// Never reuse the old operation ID; a new upload needs new user intent.
    @discardableResult public func discardFencedCloudDispatch(account: SyncAccount, id: UUID,
                                                              proof: ClipCloudFenceProof) throws -> Bool {
        try transaction {
            try requireActiveCloudAccount(account)
            guard proof.account == account, proof.operation == id else { throw ClipCloudQueueError.reconciliationRequired }
            guard try cloudIntent(account:account,id:id) != nil else { return false }
            guard try hasCloudDispatch(id) else { throw ClipCloudQueueError.notDispatched }
            try execute("DELETE FROM cloud_intents WHERE id=?",[.text(id.uuidString)])
            return true
        }
    }

    /// Capture local and acknowledged versions before downloading. Foreign
    /// account associations and any queued intent block inbound replacement.
    func prepareCloudImport(account: SyncAccount, entry: ClipCloudEntry) throws -> ClipCloudImportPlan {
        try transaction(begin:"BEGIN") {
            try makeCloudImportPlan(account:account,entry:entry)
        }
    }

    private func makeCloudImportPlan(account: SyncAccount, entry: ClipCloudEntry) throws -> ClipCloudImportPlan {
        try requireActiveCloudAccount(account)
        let key = try accountKey(account)
        let id = entry.id
        let current = try currentCloudPayload(id)
        let gen = try generation(id)
        let base = try query("SELECT entry FROM cloud_acknowledged WHERE account=? AND clip_id=?",
                             [.blob(key),.text(id.uuidString)]) {
            try decoder.decode(ClipCloudEntry.self,from:blob($0,0))
        }.first
        guard base == nil || base?.id == id else { throw ClipCloudQueueError.invalidReferenceIndex }
        let pending = try !query("SELECT 1 FROM cloud_intents WHERE clip_id=? LIMIT 1",
                                 [.text(id.uuidString)],row:{ _ in true }).isEmpty
        let foreign = try !query("SELECT 1 FROM cloud_acknowledged WHERE account<>? AND clip_id=? LIMIT 1",
                                 [.blob(key),.text(id.uuidString)],row:{ _ in true }).isEmpty
        let decision: ClipCloudImportDecision
        if pending || foreign {
            decision = .conflict
        } else if base?.version == entry.version {
            guard base == entry else { throw ClipCloudQueueError.invalidReferenceIndex }
            decision = current == entry.payload || entry.disposition != .synchronized ? .unchanged : .conflict
        } else if let current {
            if base?.disposition == .synchronized, base?.payload == current {
                decision = entry.disposition == .synchronized ? .update : .recordTombstone
            } else {
                // Existing local-only or independently modified content is
                // never silently bound or overwritten.
                decision = .conflict
            }
        } else if try base?.disposition == .synchronized || hasLocalCloudDeletion(id) {
            // A previously synchronized clip absent locally may have been
            // intentionally deleted. Never resurrect it automatically.
            decision = entry.disposition == .synchronized ? .conflict : .recordTombstone
        } else {
            decision = entry.disposition == .synchronized ? .insert : .recordTombstone
        }
        return .init(account:account,entry:entry,baseline:base,local:current,generation:gen,decision:decision)
    }

    private func hasLocalCloudDeletion(_ id: UUID) throws -> Bool {
        try !query("SELECT 1 FROM cloud_local_deletions WHERE clip_id=?",[.text(id.uuidString)],row:{ _ in true }).isEmpty
    }

    /// Only verified reference envelopes enter SQLite. Build search text
    /// outside the write transaction and compare the complete baseline again
    /// inside it. A changed clip or queue wins over a downloaded snapshot.
    func applyCloudImport(_ plan: ClipCloudImportPlan) throws -> ClipCloudImportDecision {
        guard plan.decision == .insert || plan.decision == .update || plan.decision == .recordTombstone else {
            return plan.decision
        }
        let indexed = try indexCloudPayload(plan.entry.payload)
        return try transaction {
            try Task.checkCancellation()
            guard try makeCloudImportPlan(account:plan.account,entry:plan.entry) == plan else { return .conflict }
            let id = plan.entry.id
            switch plan.decision {
            case .insert:
                guard let payload = plan.entry.payload else { throw ClipCloudQueueError.invalidReferenceIndex }
                try insertRecord(id:id,title:payload.title,created:payload.createdAt,marker:payload.marker,
                                 tags:payload.tags,parts:indexed)
            case .update:
                guard let payload = plan.entry.payload else { throw ClipCloudQueueError.invalidReferenceIndex }
                try execute("UPDATE clips SET title=?,title_search=?,created=?,marker=? WHERE id=?",
                            [.text(payload.title),.text(Self.searchKey(payload.title)),.real(payload.createdAt.timeIntervalSinceReferenceDate),
                             try payload.marker.map { .blob(try encoder.encode($0)) } ?? .null,.text(id.uuidString)])
                try replaceTags(id,payload.tags)
                try replaceParts(id,indexed)
            case .recordTombstone:
                guard plan.entry.payload == nil else { throw ClipCloudQueueError.invalidReferenceIndex }
            case .unchanged, .conflict:
                return plan.decision
            }
            try execute("INSERT OR REPLACE INTO cloud_acknowledged VALUES (?,?,?)",
                        [.blob(try accountKey(plan.account)),.text(id.uuidString),.blob(try encoder.encode(plan.entry))])
            return plan.decision
        }
    }

    private func indexCloudPayload(_ value: ClipCloudPayload?) throws -> [IndexedPart] {
        var indexed: [IndexedPart] = []
        if let payload = value {
            guard !payload.parts.isEmpty,
                  Note.normalizedTags(payload.tags) == payload.tags else { throw ClipCloudQueueError.invalidReferenceIndex }
            for ref in payload.assets { _ = try assets.file(for:ref) }
            for part in payload.parts {
                try Task.checkCancellation()
                guard part.html == nil || part.htmlSegments == nil,
                      (part.mediaFile == nil) == (part.mediaIdentity == nil),
                      part.mediaFile != nil || (part.mediaKind == nil && part.mediaFilename == nil),
                      part.mediaFilename.map(MediaFileReference.validFilename) ?? true,
                      part.text.byteCount <= 32 * 1024 * 1024,
                      let text = String(data:try assets.data(for:part.text),encoding:.utf8) else {
                    throw ClipCloudQueueError.invalidReferenceIndex
                }
                if let html = part.htmlSegments {
                    guard html.byteCount >= 0, !html.segments.isEmpty, html.segments.count <= 513 else {
                        throw ClipCloudQueueError.invalidReferenceIndex
                    }
                    var remaining = Int64(html.byteCount)
                    for segment in html.segments {
                        let bytes = segment.asset.byteCount
                        guard bytes >= 0 else { throw ClipCloudQueueError.invalidReferenceIndex }
                        if segment.base64 {
                            let groups = bytes / 3 + (bytes % 3 == 0 ? 0 : 1)
                            guard groups <= remaining / 4 else { throw ClipCloudQueueError.invalidReferenceIndex }
                            remaining -= groups * 4
                        } else {
                            guard bytes <= remaining else { throw ClipCloudQueueError.invalidReferenceIndex }
                            remaining -= bytes
                        }
                    }
                    guard remaining == 0 else { throw ClipCloudQueueError.invalidReferenceIndex }
                }
                indexed.append(.init(part:part,search:Self.searchKey(text),
                                     summary:String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(500))))
            }
        }
        return indexed
    }

    /// An explicitly selected conflicting remote version can become an
    /// independent local-only copy. Receipt and clip insertion are atomic;
    /// retries cannot recreate a copy the user has since deleted.
    func saveCloudConflictCopy(_ plan: ClipCloudImportPlan) throws -> UUID? {
        guard plan.decision == .conflict, plan.entry.disposition == .synchronized,
              let payload = plan.entry.payload, payload.id == plan.entry.id else {
            throw ClipCloudPlanningError.invalidIntent
        }
        let indexed = try indexCloudPayload(payload)
        return try transaction {
            try requireActiveCloudAccount(plan.account)
            let args: [Value] = [.blob(try accountKey(plan.account)),.text(plan.entry.id.uuidString),.text(plan.entry.version.uuidString)]
            if let existing = try query("SELECT copy_id FROM cloud_conflict_copies WHERE account=? AND clip_id=? AND version=?",args,row:{ try uuid($0,0) }).first {
                return try generation(existing) == nil ? nil : existing
            }
            guard try makeCloudImportPlan(account:plan.account,entry:plan.entry) == plan else { throw ClipCloudQueueError.staleLocalClip }
            let id = UUID()
            try insertRecord(id:id,title:payload.title,created:payload.createdAt,marker:payload.marker,tags:payload.tags,parts:indexed)
            try execute("INSERT INTO cloud_conflict_copies VALUES (?,?,?,?)",args + [.text(id.uuidString)])
            return id
        }
    }

    /// Local evidence only; not an assertion of the latest server state.
    public func cloudState(account: SyncAccount, clipID: UUID) throws -> ClipCloudLocalState {
        try transaction(begin:"BEGIN") { try cloudStateInTransaction(account:account,clipID:clipID) }
    }

    public struct CloudSelection: Equatable, Sendable {
        public let id: UUID
        public let generation: Int
        public let state: ClipCloudLocalState
    }

    public func cloudSelections(account: SyncAccount, ids: Set<UUID>) throws -> [CloudSelection] {
        guard !ids.isEmpty, ids.count <= 40 else { throw ClipCloudPlanningError.invalidIntent }
        return try transaction(begin:"BEGIN") {
            try requireActiveCloudAccount(account)
            return try ids.sorted { $0.uuidString < $1.uuidString }.map { id in
                guard let generation = try generation(id) else { throw ClipCloudQueueError.staleLocalClip }
                return .init(id:id,generation:generation,state:try cloudStateInTransaction(account:account,clipID:id))
            }
        }
    }

    /// Verify the exact user-confirmed baseline and create a durable intent in
    /// the same transaction. Never silently restore a tombstone or change
    /// the remote CAS version after confirmation.
    public func enqueueConfirmedCloudSelection(account: SyncAccount, selection: CloudSelection,
                                               publish: Bool, allowRestore: Bool) throws -> ClipCloudIntent? {
        try transaction {
            try requireActiveCloudAccount(account)
            guard try generation(selection.id) == selection.generation,
                  try cloudStateInTransaction(account:account,clipID:selection.id) == selection.state else {
                throw ClipCloudQueueError.staleLocalClip
            }
            let version: UUID?
            let restore: Bool
            switch selection.state {
            case .localOnly:
                guard publish else { return nil }
                version = nil; restore = false
            case .localChanges(let known):
                version = known; restore = false
            case .synchronized(let known):
                guard !publish else { return nil }
                version = known; restore = false
            case .withdrawn(let known),.deleted(let known):
                guard publish else { return nil }
                guard allowRestore else { throw ClipCloudPlanningError.invalidIntent }
                version = known; restore = true
            default: throw ClipCloudQueueError.reconciliationRequired
            }
            let payload = publish ? try currentCloudPayload(selection.id) : nil
            if publish && payload == nil { throw ClipCloudQueueError.staleLocalClip }
            let item = ClipCloudIntent(account:account,clipID:selection.id,kind:publish ? .publish : .withdraw,
                                      expectedVersion:version,payload:payload,explicitlyRestore:restore)
            try saveCloudIntent(item)
            return item
        }
    }

    private func cloudStateInTransaction(account: SyncAccount, clipID: UUID) throws -> ClipCloudLocalState {
            let key = try accountKey(account)
            if let id = try query("SELECT id FROM cloud_intents WHERE account=? AND clip_id=?",
                                  [.blob(key),.text(clipID.uuidString)],row:{ try uuid($0,0) }).first {
                guard let item = try cloudIntent(account:account,id:id) else { throw ClipCloudQueueError.invalidReferenceIndex }
                if try hasCloudDispatch(id) { return .reconciliationRequired(id) }
                if item.kind == .publish, try currentCloudPayload(clipID) != item.payload { return .stalePending(id) }
                return .pending(id)
            }
            guard let entry = try query("SELECT entry FROM cloud_acknowledged WHERE account=? AND clip_id=?",
                                        [.blob(key),.text(clipID.uuidString)],row:{
                try decoder.decode(ClipCloudEntry.self,from:blob($0,0))
            }).first else { return .localOnly }
            guard entry.id == clipID else { throw ClipCloudQueueError.invalidReferenceIndex }
            switch entry.disposition {
            case .synchronized:
                guard let payload = entry.payload, payload.id == clipID else { throw ClipCloudQueueError.invalidReferenceIndex }
                return try currentCloudPayload(clipID) == payload ? .synchronized(entry.version) : .localChanges(entry.version)
            case .withdrawn:
                guard entry.payload == nil else { throw ClipCloudQueueError.invalidReferenceIndex }
                return .withdrawn(entry.version)
            case .deleted:
                guard entry.payload == nil else { throw ClipCloudQueueError.invalidReferenceIndex }
                return .deleted(entry.version)
            }
    }
}
