#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
python3 - <<'PY'
from html.parser import HTMLParser
from pathlib import Path
import re

root = Path("Website")
pages = [root / "index.html", root / "privacy.html", root / "downloads.html", root / "guide" / "index.html"]
class Check(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links=[]
        self.title=False
        self.in_title=False
    def handle_starttag(self, tag, attrs):
        attrs=dict(attrs)
        if tag=="a" and attrs.get("href"): self.links.append(attrs["href"])
        if tag=="title": self.in_title=True
    def handle_endtag(self, tag):
        if tag=="title": self.in_title=False
    def handle_data(self, data):
        if self.in_title and data.strip(): self.title=True

for page in pages:
    if not page.is_file(): raise SystemExit(f"missing page: {page}")
    html=page.read_text(encoding="utf-8")
    parser=Check(); parser.feed(html); parser.close()
    if not parser.title: raise SystemExit(f"missing title: {page}")
    if "<!doctype html>" not in html.lower(): raise SystemExit(f"missing doctype: {page}")
    for href in parser.links:
        if href.startswith(("https://","http://","mailto:","#","tel:")): continue
        local_href=href.split("#",1)[0]\n        target=((root / local_href.lstrip("/")) if local_href.startswith("/") else (page.parent / local_href)).resolve()
        if not target.exists(): raise SystemExit(f"broken local link in {page}: {href}")
    print(f"HTML_PASS {page}")
home=(root/"index.html").read_text(encoding="utf-8")
for token in ("For designers","For learners","Local first","iCloud","/privacy.html","/guide/","/downloads.html"):
    if token not in home: raise SystemExit(f"homepage missing expected content: {token}")
privacy=(root/"privacy.html").read_text(encoding="utf-8")
for token in ("clipboard","iCloud","local","Contact"):
    if token.lower() not in privacy.lower(): raise SystemExit(f"privacy page missing: {token}")
print("CONTENT_CONTRACT_PASS")
PY
rm -rf Website/dist
mkdir -p Website/dist/clip-website
cp -R Website/index.html Website/privacy.html Website/downloads.html Website/guide Website/updates.json Website/dist/clip-website/
cat > Website/dist/clip-website/README.txt <<'EOF'
ioant-Clip public website static package
Upload the contents of this directory to the document root configured for clip.ioant.com.
No build runtime, database, secrets, or server-side application is required.
EOF
cd Website/dist
zip -qr clip-website.zip clip-website
unzip -t clip-website.zip
printf '\nPACKAGE=%s\n' "$ROOT/Website/dist/clip-website.zip"
printf 'FILES=%s\n' "$(find clip-website -type f | wc -l | tr -d ' ')"
printf 'BYTES=%s\n' "$(wc -c < clip-website.zip | tr -d ' ')"
