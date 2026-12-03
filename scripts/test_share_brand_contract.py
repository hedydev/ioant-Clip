from pathlib import Path
import json
root=Path(__file__).resolve().parents[1]
share=(root/"Extensions/Share/ShareViewController.swift").read_text()
loader=(root/"Extensions/Share/ShareURLPageLoader.swift").read_text()
spec=(root/"scripts/prepare_capture_extensions.py").read_text()
reader=(root/"App/Platform/WebKit/PreviewWebView.swift").read_text()
assert 'UIImage(named: "ClipBrandLogo")' in share
assert 'localized("settings.brand.description")' in share
assert 'UIScrollView()' in share and 'share.supportedTitle' in share
assert 'scene?.screen.bounds.size' in share and 'ShareURLPageLoader(viewport:' in share
assert 'ShareURLPageLoader(width: max(320, view.bounds.width))' not in share
assert 'prefersDesktop ? .desktop : .mobile' in loader
assert 'App/Resources/Brand.xcassets' in spec
assert 'available/naturalWidth' in reader and "'transform','scale('" in reader
keys=json.loads((root/"App/Localization/Localizable.xcstrings").read_text())["strings"]
for key in ("share.supportedTitle","share.supportedPage","share.supportedLink","share.supportedItems"):
    assert len(keys[key]["localizations"])==5
print("PASS: shared brand asset, capture capabilities, device viewport and fixed archive fit")
