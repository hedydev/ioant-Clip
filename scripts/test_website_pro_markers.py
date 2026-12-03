from pathlib import Path
import json, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
key="Clip markers (Favorites, Important, and custom colors)"
catalog=json.loads((root/"Website/i18n/catalog.json").read_text())
policy=(root/"Sources/ClipCore/Commerce/ClipPurchasePolicy.swift").read_text()
assert "permitsMarkers(for access: Access) -> Bool { access == .pro }" in policy
with tempfile.TemporaryDirectory(prefix="clip-pricing-") as d:
 (Path(d)/"guide").mkdir()
 subprocess.run([sys.executable,str(root/"scripts/localize-website.py"),str(root/"Website"),d],check=True)
 for locale in ("en","zh-Hans","zh-Hant","ja","ko"):
  path=Path(d)/("pricing.html" if locale=="en" else locale+"/pricing.html")
  source=path.read_text()
  addition="<li>"+(key if locale=="en" else catalog[locale][key])+"</li>"
  assert source.count(addition)==1
  assert addition in source.split('<article class="card pro">',1)[1].split("</article>",1)[0]
  print("PRO_MARKERS_LOCALE_PASS",locale)
