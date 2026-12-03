#!/usr/bin/env python3
"""Build crawlable locale pages from the English marketing source and a strict translation catalog."""
from html import escape, unescape
from pathlib import Path
import json
import re
import sys
from pro_website_style import style_pro_html

source, target = map(Path, sys.argv[1:])
catalogs = json.loads((source / "i18n/catalog.json").read_text(encoding="utf-8"))
languages = {"en": "English", "zh-Hans": "简体中文", "zh-Hant": "繁體中文", "ja": "日本語", "ko": "한국어"}
nav_labels = {"en": "Language", "zh-Hans": "语言", "zh-Hant": "語言", "ja": "言語", "ko": "언어"}
pages = ("index.html", "pricing.html", "downloads.html", "privacy.html", "support.html", "terms.html", "changelog.html")
neutral = {"ioant", "Clip", "Mac · iPhone · iPad", "01", "02", "03", "↗", "Aa", "macOS", "iPhone & iPad", "Free"}
base = "https://clip.ioant.com"

def url(locale, page):
    if page == "guide":
        return f"/guide/{locale}.html"
    prefix = "" if locale == "en" else "/" + locale
    return prefix + ("/" if page == "index.html" else "/" + page)

def language_nav(locale, page):
    items = []
    for code, label in languages.items():
        destination = page
        current = ' aria-current="page"' if code == locale else ""
        items.append(f'<a href="{url(code, destination)}" lang="{code}" hreflang="{code}"{current}>{label}</a>')
    return f'<nav class="locale-nav" aria-label="{nav_labels[locale]}"><span>{nav_labels[locale]}</span>{"".join(items)}</nav>'

def localize(html, locale, page):
    translations = catalogs.get(locale, {})
    missing = set()
    def translate(raw):
        key = unescape(raw.strip())
        if not key or locale == "en" or key in neutral:
            return raw
        if key not in translations:
            missing.add(key)
            return raw
        leading = raw[:len(raw) - len(raw.lstrip())]
        trailing = raw[len(raw.rstrip()):]
        return leading + escape(translations[key], quote=False) + trailing

    # The authored templates contain no script; keep CSS and tag attributes intact.
    html = re.sub(r'<html lang="en">', f'<html lang="{locale}">', html, count=1)
    if locale != "en":
        pieces = re.split(r'(<style\b[^>]*>[\s\S]*?</style>|<[^>]+>)', html)
        for i, piece in enumerate(pieces):
            if piece.startswith("<style"):
                continue
            if piece.startswith("<"):
                # Translate accessible labels, descriptions and social metadata.
                piece = re.sub(r'aria-label="([^"]*)"', lambda m: 'aria-label="' + escape(unescape(translate(m[1])), quote=True) + '"', piece)
                if re.match(r'<meta (?:name="description"|property="og:(?:title|description)")', piece):
                    piece = re.sub(r'content="([^"]*)"', lambda m: 'content="' + escape(unescape(translate(m[1])), quote=True) + '"', piece)
                pieces[i] = piece
            else:
                pieces[i] = translate(piece)
        html = "".join(pieces)
        if missing:
            raise SystemExit(f"{locale}/{page}: missing translations: {sorted(missing)}")
        # Keep all localized site links in the selected language.
        html = re.sub(r'href="/(pricing\.html|downloads\.html|privacy\.html|support\.html|terms\.html|changelog\.html)?"', lambda m: f'href="{url(locale, m[1] or "index.html")}"', html)
        html = html.replace('href="/guide/"', f'href="/guide/{locale}.html"')
    html = html.replace('href="/guide/"', f'href="/guide/{locale}.html"')
    html = re.sub(r'<link rel="canonical" href="[^"]*">', f'<link rel="canonical" href="{base}{url(locale,page)}">', html)
    alternate = ""
    if page in pages:
        alternate = "\n".join(f'<link rel="alternate" hreflang="{code}" href="{base}{url(code,page)}">' for code in languages)
        alternate += f'\n<link rel="alternate" hreflang="x-default" href="{base}{url("en",page)}">'
    html = html.replace("</head>", alternate + '\n<link rel="stylesheet" href="/assets/locale.css">\n</head>', 1)
    html = html.replace("</header>", "</header>\n" + language_nav(locale,page), 1)
    return style_pro_html(html)

for locale in languages:
    for page in pages:
        dest = target / page if locale == "en" else target / locale / page
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(localize((source / page).read_text(encoding="utf-8"),locale,page),encoding="utf-8")
        print(f"LOCALE_PASS {locale}/{page}")


# Wrap the same self-contained app document only in the website staging directory.
# Extract the actual localized homepage header/footer so their navigation cannot drift.
for locale in languages:
    source_path = source / "guide" / (locale + ".html")
    guide = source_path.read_text(encoding="utf-8")
    marker = f'<html lang="{locale}" data-platform="all" data-theme="auto">'
    assert marker in guide
    assert '<body class="guide-page">' in guide
    home_path = target / "index.html" if locale == "en" else target / locale / "index.html"
    home = home_path.read_text(encoding="utf-8")
    header = re.search(r'<header>.*?</header>', home, re.S).group(0)
    header = header.replace('href="#features"', f'href="{url(locale, "index.html")}#features"')
    header = header.replace(f'href="{url(locale, "guide")}"', f'href="{url(locale, "guide")}" aria-current="page"')
    footer = re.search(r'<footer>.*?</footer>', home, re.S).group(0)
    footer = footer.replace(f'href="{url(locale, "guide")}"', f'href="{url(locale, "guide")}" aria-current="page"')
    skip = re.search(r'<a class="skip".*?</a>', home, re.S).group(0)
    # App CSP remains offline-only. Web shell allows only same-origin CSS/brand image.
    guide = guide.replace(marker, marker.replace('data-theme="auto"', 'data-theme="light"'), 1)
    guide = guide.replace("style-src 'unsafe-inline'; img-src data:", "style-src 'self' 'unsafe-inline'; img-src 'self' data:", 1)
    metadata = f'<link rel="canonical" href="{base}{url(locale, "guide")}"><link rel="icon" href="/assets/clip.svg"><meta name="theme-color" content="#faf8fd">'
    metadata += "".join(f'<link rel="alternate" hreflang="{code}" href="{base}{url(code, "guide")}">' for code in languages)
    metadata += f'<link rel="alternate" hreflang="x-default" href="{base}{url("en", "guide")}">'
    guide = guide.replace("<style>", metadata + '<link rel="stylesheet" href="/assets/site.css"><link rel="stylesheet" href="/assets/locale.css"><style>', 1)
    guide = guide.replace('<body class="guide-page">', '<body class="guide-page">' + skip + header + language_nav(locale, "guide"), 1)
    guide = guide.replace('<main class="guide-content">', '<main class="guide-content" id="main">', 1)
    guide = guide.replace('<footer class="guide-signature">ioant-Clip</footer></main></body>', '</main>' + footer + '</body>', 1)
    # All instructional sections must be byte-identical to the bundled source.
    assert re.findall(r'<section .*?</section>', guide, re.S) == re.findall(r'<section .*?</section>', source_path.read_text(encoding="utf-8"), re.S)
    (target / "guide" / (locale + ".html")).write_text(guide, encoding="utf-8")
    if locale == "en":
        (target / "guide" / "index.html").write_text(guide, encoding="utf-8")
    print(f"GUIDE_WEB_SHELL_PASS {locale}")

# Public agreement uses Apple Standard EULA; all public pages are indexable.
entries = [url(locale,page) for locale in languages for page in pages]
entries += [f"/guide/{locale}.html" for locale in languages]
sitemap = '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
sitemap += "".join(f"  <url><loc>{base}{entry}</loc></url>\n" for entry in entries) + "</urlset>\n"
(target / "sitemap.xml").write_text(sitemap,encoding="utf-8")
(target / "robots.txt").write_text(f"User-agent: *\nAllow: /\nSitemap: {base}/sitemap.xml\n",encoding="utf-8")
