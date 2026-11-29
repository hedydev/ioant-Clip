"""Read-only V2 activation gate. Emit only local inventory metadata."""
import hashlib, json, pathlib, sqlite3

support = pathlib.Path.home() / "Library/Application Support"
legacy = support / "ioant-Note"
fingerprints = {}
for name in ("notes.json", "notes.sqlite3", "notes.sqlite3-wal", "cloudkit-remote-checkpoint-v1.json"):
    path = legacy / name
    if path.is_file():
        h = hashlib.sha256()
        with path.open("rb") as f:
            for chunk in iter(lambda: f.read(1024*1024), b""):
                h.update(chunk)
        fingerprints[name] = h.hexdigest()
db = support / "ioant-Clip-V2/library-v2.sqlite3"
result = {"legacy": fingerprints, "v2Ready": False, "v2IDs": []}
if db.is_file():
    with sqlite3.connect(db.resolve().as_uri()+"?mode=ro",uri=True,timeout=3) as c:
        c.execute("BEGIN")
        version = c.execute("PRAGMA user_version").fetchone()[0]
        tables = {x[0] for x in c.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        expected = {"clips","clip_parts","clip_tags","tag_colors","assets","part_assets","capture_receipts"}
        if version != 2 or tables != expected:
            raise SystemExit("unexpected V2 schema")
        if c.execute("PRAGMA foreign_key_check").fetchone() is not None:
            raise SystemExit("V2 foreign key violation")
        result["v2IDs"] = [x[0] for x in c.execute("SELECT id FROM clips ORDER BY id")]
        result["v2Ready"] = True
        c.rollback()
print(json.dumps(result))
