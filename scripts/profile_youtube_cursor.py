"""Read-only cursor diagnostic for the reported YouTube clip; never output saved markup."""
import json, pathlib, sqlite3, re
from html.parser import HTMLParser
from collections import Counter

class CursorStyles(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.values=Counter()
        self.hidden=Counter()
    def handle_starttag(self, tag, attrs):
        style=dict(attrs).get("style") or ""
        for match in re.finditer(r"(?:^|;)\s*cursor\s*:\s*([^;]+)",style,re.I):
            value=match.group(1).strip().lower()
            if value in ("none","none !important","none!important"):
                self.hidden[tag]+=1
            self.values[value.split("!")[0].strip()]+=1

db=pathlib.Path.home()/"Library/Application Support/ioant-Note/notes.sqlite3"
if not db.is_file(): raise SystemExit("BLOCKED: daily database not found")
with sqlite3.connect(db.resolve().as_uri()+"?mode=ro",uri=True,timeout=3) as c:
    c.execute("PRAGMA query_only=ON")
    rows=c.execute("SELECT id FROM notes WHERE title LIKE ? AND title LIKE ? ORDER BY created DESC",("%HANJIN%","%YouTube%")).fetchall()
    print("matching_clips=%d"%len(rows))
    if not rows: raise SystemExit("BLOCKED: matching clip not found")
    for i,(identifier,) in enumerate(rows[:10],1):
        parser=CursorStyles()
        for (payload,) in c.execute("SELECT payload FROM parts WHERE note_id=? ORDER BY position",(identifier,)):
            parser.feed(json.loads(payload).get("html") or "")
        print("match=%d cursor_none=%d hidden_tag_counts=%s cursor_declarations=%d"%(i,sum(parser.hidden.values()),dict(parser.hidden),sum(parser.values.values())))
