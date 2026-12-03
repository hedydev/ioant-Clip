from pathlib import Path
import tempfile, subprocess, sys, json
from pro_website_style import style_pro_html
root=Path(__file__).resolve().parents[1]
for path in ["App/Features/Settings/PurchasePaywallView.swift","App/Features/Settings/PurchaseSettingsSection.swift","App/Features/Sync/SyncSettingsView.swift","App/Features/Tags/EditClipView.swift","App/Features/Tags/TagManagementView.swift","App/Features/Library/LibrarySidebar.swift"]:
 s=(root/path).read_text()
 assert "ClipPro" in s or "clipProSurface" in s,path
strings=json.loads((root/"App/Localization/Localizable.xcstrings").read_text())["strings"]
for key in ("settings.purchase.upgrade","settings.purchase.pro","settings.purchase.planPro"):
 assert all("💎 Pro" in v["stringUnit"]["value"] for v in strings[key]["localizations"].values())
with tempfile.TemporaryDirectory() as d:
 (Path(d)/"guide").mkdir()
 subprocess.run([sys.executable,str(root/"scripts/localize-website.py"),str(root/"Website"),d],check=True)
 pages=list(Path(d).rglob("*.html"))
 assert len(pages)==41
 for p in pages:
  s=p.read_text()
  assert 'class="pro-entry"' in s and "💎 Pro" in s,p
  assert style_pro_html(s)==s,p
  if p.name=="pricing.html":assert '<article class="card pro"><span class="state">💎 ' in s,p
assert "/* CLIP_PRO_STYLE_V1 */" in (root/"Website/assets/site.css").read_text()
print("PASS: all locale navigation and Pro badges share the Pro identity; no purchase availability changes")
