import json, pathlib, re
root=pathlib.Path(__file__).resolve().parents[1]/"BrowserExtension"
locales=["en","zh_CN","zh_TW","ja","ko"]
catalogs=[json.loads((root/"_locales"/l/"messages.json").read_text()) for l in locales]
keys=set(catalogs[0])
for locale, catalog in zip(locales,catalogs):
    assert set(catalog)==keys, locale
    assert all(v["message"].strip() for v in catalog.values()),locale
html=(root/"Popup/popup.html").read_text()
assert set(re.findall(r'data-i18n="([^"]+)"',html)) == {"popup_description","popup_page","popup_page_detail","popup_viewport","popup_viewport_detail","popup_selection","popup_selection_detail"}
assert re.findall(r'<button id="([^"]+)"',html) == ["page","viewport","selection"]
assert not re.search(r'<input\b',html)
assert (root/"Icons/icon-48.png").is_file()
assert len(re.findall(r"<img\b",html))==1
assert 'src="../Icons/icon-48.png"' in html
assert "CaptureEngine/" not in html
assert 'data-platform="desktop"' in html
assert 'data-transport="chromium"' in html
assert 'data-ready="pending"' in html
assert '<style id="popup-critical-css">\n'+(root/"Popup/popup.css").read_text()+'</style>' in html
assert '<link rel="stylesheet"' not in html
assert 'stroke-width="1.15"' in html
assert '<script defer src="localization.js"></script>' in html
assert '<script defer src="popup.js"></script>' in html
assert 'min-width: 320px' in (root/"Popup/popup.css").read_text()
assert 'max-width: 100vw' not in (root/"Popup/popup.css").read_text()
for path in [root/"Popup/popup.js",root/"Popup/localization.js",root/"CaptureEngine/capture.js",root/"CaptureEngine/viewport.js"]:
    for key in re.findall(r"'((?:error|status)_[a-z_]+)'",path.read_text()):
        assert key in keys,(path,key)
for key in re.findall(r'data-i18n="([^"]+)"',html):
    assert key in keys,key
manifest=json.loads((root/"manifest.json").read_text())
assert manifest["default_locale"]=="en"
for key in re.findall(r'__MSG_([a-z_]+)__',json.dumps(manifest)):
    assert key in keys,key
assert all((root/"Popup"/path).resolve().is_file() for path in re.findall(r'<script (?:defer )?src="([^"]+)"',html))
print(f"Extension localization coverage: {len(keys)} keys x {len(locales)} locales")
