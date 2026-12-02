#!/usr/bin/env python3
"""Build crawlable locale pages from the English marketing source and a strict translation catalog."""
from html import escape, unescape
from pathlib import Path
import json
import re
import sys

source, target = map(Path, sys.argv[1:])
catalogs = json.loads((source / "i18n/catalog.json").read_text(encoding="utf-8"))
languages = {"en": "English", "zh-Hans": "简体中文", "zh-Hant": "繁體中文", "ja": "日本語", "ko": "한국어"}
nav_labels = {"en": "Language", "zh-Hans": "语言", "zh-Hant": "語言", "ja": "言語", "ko": "언어"}
fallback_labels = {"zh-Hans": "英文", "zh-Hant": "英文", "ja": "英語", "ko": "영어"}
marketing = ("index.html", "pricing.html", "downloads.html")
fallback = ("privacy.html", "support.html", "terms.html", "changelog.html")
neutral = {"ioant", "Clip", "Mac · iPhone · iPad", "01", "02", "03", "↗", "Aa", "macOS", "iPhone & iPad", "Free"}
base = "https://clip.ioant.com"

def url(locale, page):
    prefix = "" if locale == "en" else "/" + locale
    return prefix + ("/" if page == "index.html" else "/" + page)

def language_nav(locale, page):
    # Untranslated pages link to localized landing pages, never pretend to be translated.
    items = []
    for code, label in languages.items():
        destination = page if page in marketing or code == "en" else "index.html"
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
        # Localized marketing pages and guide; other pages visibly link to English.
        html = re.sub(r'href="/(pricing\.html|downloads\.html)?"', lambda m: f'href="{url(locale, m[1] or "index.html")}"', html)
        html = html.replace('href="/guide/"', f'href="/guide/{locale}.html"')
        def fallback_link(m):
            return m[1] + m[2] + f' <span class="locale-fallback">({fallback_labels[locale]})</span>' + m[3]
        html = re.sub(r'(<a\b[^>]*href="/(?:privacy|support|terms|changelog)\.html"[^>]*>)([\s\S]*?)(</a>)', fallback_link, html)
    html = re.sub(r'<link rel="canonical" href="[^"]*">', f'<link rel="canonical" href="{base}{url(locale,page)}">', html)
    alternate = ""
    if page in marketing:
        alternate = "\n".join(f'<link rel="alternate" hreflang="{code}" href="{base}{url(code,page)}">' for code in languages)
        alternate += f'\n<link rel="alternate" hreflang="x-default" href="{base}{url("en",page)}">'
    html = html.replace("</head>", alternate + '\n<link rel="stylesheet" href="/assets/locale.css">\n</head>', 1)
    html = html.replace("</header>", "</header>\n" + language_nav(locale,page), 1)
    return html

for locale in languages:
    for page in marketing:
        dest = target / page if locale == "en" else target / locale / page
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(localize((source / page).read_text(encoding="utf-8"),locale,page),encoding="utf-8")
        print(f"LOCALE_PASS {locale}/{page}")
for page in fallback:
    (target / page).write_text(localize((source / page).read_text(encoding="utf-8"),"en",page),encoding="utf-8")

# Do not index draft terms; guide and marketing links are public.
entries = [url(locale,page) for locale in languages for page in marketing]
entries += ["/privacy.html", "/support.html", "/changelog.html", "/guide/"]
entries += [f"/guide/{locale}.html" for locale in languages]
sitemap = '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
sitemap += "".join(f"  <url><loc>{base}{entry}</loc></url>\n" for entry in entries) + "</urlset>\n"
(target / "sitemap.xml").write_text(sitemap,encoding="utf-8")
(target / "robots.txt").write_text(f"User-agent: *\nAllow: /\nSitemap: {base}/sitemap.xml\n",encoding="utf-8")
