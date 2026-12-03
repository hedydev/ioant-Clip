"""Validate app and website share the same self-contained localized pages."""
from pathlib import Path
from html.parser import HTMLParser
import re
root=Path(__file__).resolve().parents[1]
guide=root/"Website/guide"
locales=("en","zh-Hans","zh-Hant","ja","ko")
expected={"start":"all","macSafari":"mac","chrome":"mac","screen":"mac","mobileSafari":"ios","mobileShare":"ios","captureModes":"all","cloud":"all","privacy":"all"}
class Guide(HTMLParser):
    def __init__(self):
        super().__init__(); self.sections={}; self.steps=0; self.modes=[]
    def handle_starttag(self,tag,attrs):
        attrs=dict(attrs)
        assert tag not in ("script","iframe","object","link","form"),tag
        assert not any(k.startswith("on") for k in attrs),attrs
        assert "src" not in attrs and "href" not in attrs,attrs
        if tag=="section": self.sections[attrs["id"]]=attrs["data-for"]
        if tag=="li": self.steps+=1
        if "data-mode" in attrs: self.modes.append(attrs["data-mode"])
shared_style=None
for lang in locales:
    s=(guide/(lang+".html")).read_text()
    assert f'<html lang="{lang}" data-platform="all" data-theme="auto">' in s
    assert "default-src 'none'" in s
    assert '<body class="guide-page"><main class="guide-content">' in s
    style=re.search(r"<style>(.*?)</style>",s,re.S).group(1)
    if shared_style is None: shared_style=style
    assert style==shared_style,lang
    assert "--guide-bg:#faf8fd" in style and "--guide-accent:#6c4aa1" in style
    assert ':root[data-theme="dark"]' in style
    assert "url(" not in style
    assert "Chrome / Edge" not in s and "edge://extensions" not in s
    assert '[data-platform="mac"] [data-for="ios"]' in s
    assert '[data-platform="ios"] [data-for="mac"]' in s
    p=Guide(); p.feed(s); assert p.sections==expected and p.steps==25 and p.modes==["page","viewport","selection"],(lang,p.sections,p.steps)
    locale={"en":"en","zh-Hans":"zh_CN","zh-Hant":"zh_TW","ja":"ja","ko":"ko"}[lang]
    import json, html
    catalog=json.loads((root/"BrowserExtension/_locales"/locale/"messages.json").read_text())
    for mode in p.modes:
        assert html.escape(catalog["popup_"+mode]["message"]) in s
    assert f'href="{lang}.html"' in (guide/"index.html").read_text()
assert (root/"project.yml").read_text().count("path: Website/guide")==2
assert '"path":"Website/guide","type":"folder","buildPhase":"resources"' in (root/"scripts/prepare_capture_extensions.py").read_text()
print("PASS: 5 offline HTML guide pages, platform filtering, native resource configuration and website language index")

view=(root/"App/Features/Settings/UsageGuideView.swift").read_text()
document=(root/"App/Features/Settings/UsageGuideDocument.swift").read_text()
assert 'clipTheme.accent.palette.resolved(dark: dark)' in view
assert 'palette.reader.cssHex' in view and 'palette.panel.cssHex' in view
assert 'palette.action.cssHex' in view and 'palette.divider.cssHex' in view
assert 'clipTheme.accent.rawValue + ":" + theme' in view
assert 'colors: colors' in view and '^#[0-9A-Fa-f]{6}$' in document
print("PASS: runtime theme tokens injected into all offline guide locales; website originals unchanged")

native=(root/"App/Features/Settings/UsageGuideNativePage.swift").read_text()
sidebar=(root/"App/Features/Library/LibrarySidebar.swift").read_text()
library=(root/"App/Features/Library/LibraryView.swift").read_text()
assert 'Image(systemName: "lightbulb")' in sidebar and 'Image("ClipBrandLogo")' in sidebar
assert 'if guideViewed { appSettings = true }' in sidebar and 'else { usageGuide = true }' in sidebar
assert 'ioant.clip.guide.viewed.v1' in view and 'ioant.clip.guide.viewed.v1' in library
assert 'guideViewed = true' in view and '.onAppear(perform:onViewed)' in native
assert 'UsageGuideNativePage(code:' in view and 'import WebKit' not in native
assert '.toolbarBackground(clipTheme.readerSurface, for: .navigationBar)' in view
assert '.toolbarBackground(.visible, for: .navigationBar)' in view
assert '.presentationBackground(theme.readerSurface)' in library
assert 'theme.readerSurface.ignoresSafeArea()' in native
assert 'guide/native-content.json' in native
print("PASS: first-view lightbulb -> brand settings, native iOS guide and matching presentation/nav/body surfaces")
