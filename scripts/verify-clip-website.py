#!/usr/bin/env python3
"""Read-only public acceptance of the installed Clip website, pinned to the accepted package."""
import subprocess, json, hashlib, shutil, os, zipfile, sys
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
HOST="clip.ioant.com"
IP="13.228.218.141"
ZIP=Path(__file__).resolve().parents[1]/"Website/dist/clip-website.zip"
def run(args,timeout=15):
 try:
  p=subprocess.run(args,capture_output=True,timeout=timeout)
  return p.returncode,p.stdout,p.stderr.decode("utf-8","replace").strip()
 except (OSError,subprocess.TimeoutExpired) as e:return 1,b"",str(e)
def emit(k,v):print(k,json.dumps(v,ensure_ascii=False),flush=True)
aws=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
if aws:
 rc,out,err=run([aws,"--profile","hedydev-sg","--region","ap-southeast-1","--no-cli-pager","route53","get-change","--id","/change/C0851385CLQ6B00PS5CJ","--query","ChangeInfo.Status","--output","json"])
 emit("DNS_CHANGE_STATUS",json.loads(out) if rc==0 else err[:200])
rc,out,err=run(["/usr/bin/dig","+short","NS","ioant.com"],8)
ns=out.decode().splitlines() if rc==0 else []
emit("PUBLIC_NAMESERVERS",ns)
for name in ns[:4]:
 rc,out,err=run(["/usr/bin/dig","@"+name,"+time=2","+tries=1","+short","A",HOST],5)
 emit("AUTHORITATIVE_DNS",{"ns":name,"answer":out.decode().splitlines(),"ok":rc==0})
for server in ("","@1.1.1.1","@8.8.8.8"):
 rc,out,err=run(["/usr/bin/dig"]+([server] if server else [])+["+time=3","+tries=1","+short","A",HOST],6)
 emit("RESOLVER_DNS",{"resolver":server or "local","answer":out.decode().splitlines(),"ok":rc==0})
with zipfile.ZipFile(ZIP) as z:
 expected={path:hashlib.sha256(z.read("clip-website/"+file)).hexdigest() for path,file in [("/","index.html"),("/zh-Hans/","zh-Hans/index.html"),("/zh-Hant/","zh-Hant/index.html"),("/ja/","ja/index.html"),("/ko/","ko/index.html"),("/pricing.html","pricing.html"),("/downloads.html","downloads.html"),("/privacy.html","privacy.html"),("/support.html","support.html"),("/sitemap.xml","sitemap.xml"),("/assets/site.css","assets/site.css")]}
def check(pair):
 path,direct=pair
 args=["/usr/bin/curl","--noproxy","*","--fail","--silent","--show-error","--connect-timeout","5","--max-time","10"]
 if direct:args+=["--resolve",HOST+":443:"+IP]
 rc,out,err=run(args+["https://"+HOST+path],12)
 return {"path":path,"mode":"origin" if direct else "dns","http_ok":rc==0,"content_matches":rc==0 and hashlib.sha256(out).hexdigest()==expected[path],"error":err[:240] if rc else None}
with ThreadPoolExecutor(max_workers=6) as ex:
 results=list(ex.map(check,[(path,direct) for direct in (True,False) for path in expected]))
for row in results:emit("HTTPS_CHECK",row)
origin=all(r["content_matches"] for r in results if r["mode"]=="origin")
public=all(r["content_matches"] for r in results if r["mode"]=="dns")
emit("ORIGIN_HTTPS_PASS",origin);emit("PUBLIC_HTTPS_PASS",public)
sys.exit(0 if origin and public else 1)
