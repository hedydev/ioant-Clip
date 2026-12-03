#!/usr/bin/env python3
"""Inspect only the reported Bing clip on the designated iPad. Read-only; never emit page content."""
import base64, hashlib, json, pathlib, re, sqlite3, subprocess
from html.parser import HTMLParser
from urllib.parse import urlsplit
UDID="9709BD89-EB86-4F23-9776-1040742D0CFC"
def container(kind):
    return pathlib.Path(subprocess.check_output(["/usr/bin/xcrun","simctl","get_app_container",UDID,"com.ioant.clip.ios",kind],text=True,timeout=30).strip())
root=container("data")/"Library/Application Support/ioant-Clip-V2"
import plistlib
print("installed build",plistlib.loads((container("app")/"Info.plist").read_bytes()).get("CFBundleVersion"),flush=True)
with sqlite3.connect((root/"library-v2.sqlite3").as_uri()+"?mode=ro",uri=True,timeout=3) as c:
    c.execute("PRAGMA query_only=ON")
    rows=c.execute("SELECT p.payload FROM clip_parts p JOIN clips c ON c.id=p.note_id WHERE c.title=? ORDER BY c.created DESC,p.position LIMIT 8",("Search - Microsoft Bing",)).fetchall()
# Only the matching Bing page. No unrelated data or URLs leave the device.
parts=[json.loads(row[0]) for row in rows]
parts=[p for p in parts if urlsplit(p.get("sourceURL") or "").hostname in ("bing.com","www.bing.com")]
assert parts,"Reported Bing clip not found"
p=parts[0]
def read(ref):
    sha=ref["sha256"]
    assert re.fullmatch("[a-f0-9]{64}",sha)
    file=root/"assets"/sha[:2]/sha
    assert not file.is_symlink() and file.stat().st_size==ref["byteCount"]<=64*1024*1024
    data=file.read_bytes()
    assert hashlib.sha256(data).hexdigest()==sha
    return data
if p.get("html"):
    html=read(p["html"]).decode()
else:
    html=b"".join(base64.b64encode(read(s["asset"])) if s["base64"] else read(s["asset"]) for s in p["htmlSegments"]["segments"]).decode()
print("capture mode",p.get("captureMode"),"html bytes",len(html.encode()),flush=True)
class Geometry(HTMLParser):
    def __init__(self):
        super().__init__();self.stack=[];self.count=0
    def handle_starttag(self,tag,attrs):
        a=dict(attrs)
        depth=len(self.stack)
        styles=dict((k.strip().lower(),v.strip()) for k,v in (s.split(":",1) for s in a.get("style","").split(";") if ":" in s))
        # Report only dimensions/position (never text, classes, URLs or data URLs).
        dim={k:v for k,v in styles.items() if k in ("width","height","min-width","max-width","min-height","left","right","top","position","display","margin-left","margin-right","box-sizing","background-color","zoom","transform") and re.fullmatch(r"[a-zA-Z0-9.,% ()+\-]+",v) and len(v)<100}
        if self.count<35 and (depth<=3 or (depth<=7 and ("width" in dim or "height" in dim))):
            self.count+=1
            print(json.dumps({"depth":depth,"tag":tag,"layout":a.get("data-ioant-layout") in ("page",),"v2":a.get("data-ioant-layout-version")=="2","frame":a.get("data-ioant-frame")=="1","style":dim}),flush=True)
        if tag not in {"area","base","br","col","embed","hr","img","input","link","meta","param","source","track","wbr"}:self.stack.append(tag)
    def handle_endtag(self,tag):
        if tag in self.stack:self.stack=self.stack[:len(self.stack)-1-self.stack[::-1].index(tag)]
Geometry().feed(html)
