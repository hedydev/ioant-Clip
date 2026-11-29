"""Inspect only aggregate sizes from the daily SQLite library. No content or account IDs."""
import pathlib, sqlite3, time
db=pathlib.Path.home()/"Library/Application Support/ioant-Note/notes.sqlite3"
if not db.is_file(): raise SystemExit("BLOCKED: daily library missing")
with sqlite3.connect(db.resolve().as_uri()+"?mode=ro",uri=True,timeout=3) as c:
    c.execute("PRAGMA query_only=ON")
    c.execute("BEGIN")
    for table in ("parts","revisions"):
        start=time.monotonic()
        n,total,largest=c.execute("SELECT count(*),coalesce(sum(length(payload)),0),coalesce(max(length(payload)),0) FROM "+table).fetchone()
        print(f"{table}_count={n} {table}_payload_bytes={total} {table}_largest_bytes={largest} query_ms={(time.monotonic()-start)*1000:.2f}",flush=True)
    print("note_count="+str(c.execute("SELECT count(*) FROM notes").fetchone()[0]),flush=True)
    print("enrollment_present="+str(bool(c.execute("SELECT 1 FROM library_state WHERE key='enrollment'").fetchone())).lower(),flush=True)
    c.rollback()
