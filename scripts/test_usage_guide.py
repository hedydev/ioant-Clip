"""Validate app and website share the same self-contained localized pages."""
from pathlib import Path
from html.parser import HTMLParser
import re
root=Path(__file__).resolve().parents[1]
guide=root/"Website/guide"
locales=("en","zh-Hans","zh-Hant","ja","ko")
expected={"start":"all","macSafari":"mac","chrome":"mac","screen":"mac","mobileSafari":"ios","mobileShare":"ios","cloud":"all","privacy":"all"}
class Guide(HTMLParser):
    def __init__(self):
        super().__init__(); self.sections={}; self.steps=0
    def handle_starttag(self,tag,attrs):
        attrs=dict(attrs)
        assert tag not in ("script","iframe","object","link","form"),tag
        assert not any(k.startswith("on") for k in attrs),attrs
        assert "src" not in attrs and "href" not in attrs,attrs
        if tag=="section": self.sections[attrs["id"]]=attrs["data-for"]
        if tag=="li": self.steps+=1
for lang in locales:
    s=(guide/(lang+".html")).read_text()
    assert f'<html lang="{lang}" data-platform="all" data-theme="auto">' in s
    assert "default-src 'none'" in s
    assert "Chrome / Edge" not in s and "edge://extensions" not in s
    assert '[data-platform="mac"] [data-for="ios"]' in s
    assert '[data-platform="ios"] [data-for="mac"]' in s
    p=Guide(); p.feed(s); assert p.sections==expected and p.steps==22,(lang,p.sections,p.steps)
    assert f'href="{lang}.html"' in (guide/"index.html").read_text()
assert (root/"project.yml").read_text().count("path: Website/guide")==2
assert '"path":"Website/guide","type":"folder","buildPhase":"resources"' in (root/"scripts/prepare_capture_extensions.py").read_text()
print("PASS: 5 offline HTML guide pages, platform filtering, native resource configuration and website language index")
