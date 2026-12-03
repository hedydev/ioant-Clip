from pathlib import Path
import argparse, html, json, re
root=Path(__file__).resolve().parents[1]/"Website/guide"
def text(value):
    return html.unescape(re.sub(r"<[^>]+>","",re.sub(r"<svg\b.*?</svg>","",value,flags=re.S))).strip()
def document(source):
    head=re.search(r"<h1>(.*?)</h1><p>(.*?)</p>",source,re.S)
    sections=[]
    for platform,id,body in re.findall(r'<section data-for="([^"]+)" id="([^"]+)">(.*?)</section>',source,re.S):
        h=re.search(r"<h2>(.*?)</h2><p>(.*?)</p>",body,re.S)
        note=re.search(r'<p class="capture-note">(.*?)</p>',body,re.S)
        sections.append(dict(platform=platform,id=id,title=text(h[1]),description=text(h[2]),
            steps=[text(s) for s in re.findall(r"<li>(.*?)</li>",body,re.S)],
            modes=[dict(id=m,title=text(t),description=text(d)) for m,t,d in re.findall(r'<div class="capture-mode" data-mode="([^"]+)"><h3>(.*?)</h3><p>(.*?)</p></div>',body,re.S)],
            note=text(note[1]) if note else ""))
    assert len(sections)==9 and sum(len(s["steps"]) for s in sections)==25
    return dict(title=text(head[1]),intro=text(head[2]),sections=sections)
docs={l:document((root/(l+".html")).read_text()) for l in ("en","zh-Hans","zh-Hant","ja","ko")}
file=root/"native-content.json"
parser=argparse.ArgumentParser()
parser.add_argument("--write",action="store_true")
if parser.parse_args().write:
    file.write_text(json.dumps(docs,ensure_ascii=False,indent=2)+"\n")
else:
    assert json.loads(file.read_text())==docs,"Run scripts/generate_native_guide.py --write after guide changes"
print("PASS: native guide exactly matches all five canonical HTML pages")
