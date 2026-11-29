"""Read only the explicitly reported TikTok clip; emit counts and timings, not content."""
import json, pathlib, sqlite3, time, re
db=pathlib.Path.home()/"Library/Application Support/ioant-Note/notes.sqlite3"
if not db.is_file(): raise SystemExit("BLOCKED: daily SQLite library not found")
with sqlite3.connect(db.resolve().as_uri()+"?mode=ro",uri=True,timeout=3) as c:
    c.execute("PRAGMA query_only=ON")
    start=time.monotonic()
    rows=c.execute("SELECT id FROM notes WHERE title = ? ORDER BY created DESC",("Explore - Find your favorite videos on TikTok",)).fetchall()
    if not rows:
        rows=c.execute("SELECT id FROM notes WHERE title LIKE ? ORDER BY created DESC",("%Explore - Find your favorite videos on TikTok%",)).fetchall()
    print("matching_clips=%d lookup_ms=%.1f"%(len(rows),(time.monotonic()-start)*1000),flush=True)
    if not rows: raise SystemExit("BLOCKED: target clip not found")
    for i,(identifier,) in enumerate(rows[:5],1):
        start=time.monotonic()
        parts=c.execute("SELECT payload FROM parts WHERE note_id=? ORDER BY position",(identifier,)).fetchall()
        print("match=%d parts=%d sqlite_ms=%.1f payload_bytes=%d"%(i,len(parts),(time.monotonic()-start)*1000,sum(len(p[0]) for p in parts)),flush=True)
        for index,(payload,) in enumerate(parts,1):
            start=time.monotonic()
            part=json.loads(payload)
            html=part.get("html") or ""
            print("part=%d html_utf8_bytes=%d text_chars=%d json_decode_ms=%.1f"%(index,len(html.encode()),len(part.get("text") or ""),(time.monotonic()-start)*1000),flush=True)
            print("anchors=%d tags=%d image_tags=%d video_tags=%d data_images=%d data_videos=%d max_tag_chars=%d"%(len(re.findall(r"<a(?=[\s>])",html,re.I)),html.count("<"),len(re.findall(r"<img\b",html,re.I)),len(re.findall(r"<video\b",html,re.I)),html.lower().count("data:image/"),html.lower().count("data:video/"),max((len(m.group()) for m in re.finditer(r"<[^>]*>",html)),default=0)),flush=True)
