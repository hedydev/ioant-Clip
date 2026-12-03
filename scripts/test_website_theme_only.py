from pathlib import Path
import subprocess
from clip_theme_palette import recolor_css,recolor_html
root=Path(__file__).resolve().parents[1]
base="a4ace23b137834507d0c094e3603c3b4816daed2"
for path in sorted((root/"Website").rglob("*")):
    if path.suffix not in (".html",".css") or "dist" in path.parts: continue
    rel=str(path.relative_to(root))
    old=subprocess.run(["git","show",base+":"+rel],cwd=root,check=True,capture_output=True).stdout.decode()
    expected=(recolor_css if path.suffix==".css" else recolor_html)(old)
    actual=path.read_text()
    if rel=="Website/assets/site.css":
        actual=actual.split("\n/* CLIP_PRO_STYLE_V1 */",1)[0]
    if rel=="Website/pricing.html":
        addition="<li>Clip markers (Favorites, Important, and custom colors)</li>"
        assert actual.count(addition)==1
        actual=actual.replace(addition,"",1)
        free="<li>Up to 3 custom tags, search and organization</li>"
        pro="<li>Unlimited custom tags</li>"
        assert actual.count(free)==1 and actual.count(pro)==1
        actual=actual.replace(free,"<li>Tags, search and organization</li>",1).replace(pro,"",1)
    assert actual==expected,rel
print("PASS: website changes limited to approved CSS/metadata color values; text, links and layout unchanged except approved Pro marker entitlement")
