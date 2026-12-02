#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DIST="$ROOT/Website/dist"
mkdir -p "$DIST"
if [[ -f "$DIST/clip-website.zip" ]]; then
  printf 'PREVIOUS_PACKAGE_SHA256='
  shasum -a 256 "$DIST/clip-website.zip"
fi
STAGE="$(mktemp -d "$DIST/.clip-package.XXXXXXXX")"
trap 'rm -rf -- "$STAGE"' EXIT
SITE="$STAGE/clip-website"
mkdir -p "$SITE"
cp -R Website/index.html Website/privacy.html Website/downloads.html Website/pricing.html Website/support.html Website/terms.html Website/changelog.html Website/assets Website/guide Website/updates.json "$SITE/"
python3 scripts/validate-update-feed.py "$SITE/updates.json"
python3 scripts/test_usage_guide.py
python3 scripts/localize-website.py "$ROOT/Website" "$SITE"
python3 - "$SITE" <<'PY'
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urlsplit, unquote
import json
import sys

root = Path(sys.argv[1]).resolve()
pages = sorted(root.rglob("*.html"))
required = {"index.html", "privacy.html", "downloads.html", "pricing.html", "support.html", "terms.html", "changelog.html", "guide/index.html",
            "guide/en.html", "guide/zh-Hans.html", "guide/zh-Hant.html",
            "guide/ja.html", "guide/ko.html"}

for locale in ("zh-Hans", "zh-Hant", "ja", "ko"):
    required.update(f"{locale}/{page}" for page in ("index.html", "pricing.html", "downloads.html", "privacy.html", "support.html", "terms.html", "changelog.html"))

class Page(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.links = []
        self.ids = set()
        self.in_title = False
        self.title = ""
        self.doctype = False

    def handle_decl(self, declaration):
        self.doctype |= declaration.lower() == "doctype html"

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.in_title |= tag == "title"
        if attrs.get("id"):
            if attrs["id"] in self.ids:
                raise ValueError("duplicate id: " + attrs["id"])
            self.ids.add(attrs["id"])
        for key in ("href", "src"):
            if attrs.get(key):
                self.links.append(attrs[key])

    def handle_endtag(self, tag):
        if tag == "title":
            self.in_title = False

    def handle_data(self, value):
        if self.in_title:
            self.title += value

documents = {}
for page in pages:
    parser = Page()
    parser.feed(page.read_text(encoding="utf-8"))
    parser.close()
    if not parser.doctype or not parser.title.strip():
        raise SystemExit(f"Invalid HTML metadata: {page.relative_to(root)}")
    documents[page] = parser
if not required.issubset({str(p.relative_to(root)) for p in documents}):
    raise SystemExit("Missing required website page or guide locale")

for page, document in documents.items():
    for href in document.links:
        url = urlsplit(href)
        if url.scheme or url.netloc:
            if url.scheme not in ("", "http", "https", "mailto", "tel", "data"):
                raise SystemExit(f"Unexpected URL scheme: {href}")
            continue
        path = unquote(url.path)
        if not path:
            target = page
        elif path.startswith("/"):
            target = root / path.lstrip("/")
        else:
            target = page.parent / path
        target = target.resolve()
        if target.is_dir():
            target /= "index.html"
        if root not in target.parents or not target.is_file():
            raise SystemExit(f"Broken local URL in {page.relative_to(root)}: {href}")
        if url.fragment and target in documents:
            if unquote(url.fragment) not in documents[target].ids:
                raise SystemExit(f"Broken fragment in {page.relative_to(root)}: {href}")
    print(f"HTML_PASS {page.relative_to(root)}")

home = (root / "index.html").read_text(encoding="utf-8")
for token in ("High-fidelity content clipping.", "High-fidelity copy &amp; paste", "Browser capture", "Screen capture", "Organize &amp; merge", "Media library", "Across devices, with iCloud", "Export &amp; share",
              "/privacy.html", "/guide/en.html", "/downloads.html", 'data-preview="clip-main"',
              'data-format="rich"', 'data-format="table"', 'data-format="svg"', 'data-format="code"', "Product interface illustration, based on the Mac app layout. Sample content is schematic."):
    if token not in home:
        raise SystemExit(f"Homepage missing required content: {token}")
for locale in ("", "zh-Hans", "zh-Hant", "ja", "ko"):
    doc = documents[root / locale / "index.html"]
    for feature in ("copy", "browser", "screenshot", "organize", "media", "sync", "export"):
        if "feature-" + feature not in doc.ids:
            raise SystemExit("Missing core feature: " + locale + "/" + feature)
privacy = (root / "privacy.html").read_text(encoding="utf-8")
for token in ("clipboard", "iCloud", "local", "Contact"):
    if token.lower() not in privacy.lower():
        raise SystemExit(f"Privacy page missing: {token}")
plans = (root / "pricing.html").read_text(encoding="utf-8")
for token in ("15 locally stored clips", "No local clip-count limit", "does not automatically upload", "Purchases are not available yet"):
    if token not in plans:
        raise SystemExit(f"Plans page missing entitlement disclosure: {token}")
for locale in ("", "zh-Hans", "zh-Hant", "ja", "ko"):
    for page in ("privacy.html", "terms.html", "support.html"):
        html = (root / locale / page).read_text(encoding="utf-8")
        assert 'href="mailto:hedydev@gmail.com"' in html, (locale, page)
    terms = (root / locale / "terms.html").read_text(encoding="utf-8")
    assert 'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/' in terms and 'noindex' not in terms
print("LEGAL_CONTACT_CONTRACT_PASS")
json.loads((root / "updates.json").read_text(encoding="utf-8"))
print("CONTENT_CONTRACT_PASS")
PY
(
  cd "$STAGE"
  zip -qr clip-website.zip clip-website
  unzip -t clip-website.zip
)
mv -f "$STAGE/clip-website.zip" "$DIST/clip-website.zip"
printf '\nPACKAGE=%s\n' "$DIST/clip-website.zip"
printf 'FILES=%s\n' "$(find "$SITE" -type f | wc -l | tr -d ' ')"
printf 'BYTES=%s\n' "$(wc -c < "$DIST/clip-website.zip" | tr -d ' ')"
shasum -a 256 "$DIST/clip-website.zip"
