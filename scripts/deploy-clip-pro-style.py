#!/usr/bin/env python3
"""Update only Pro navigation, badge and visual style on the existing live website."""
import os, json, subprocess, shutil, time, sys, hashlib, re, base64
from pathlib import Path
AWS=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
NAME="ioant-ls-dev-20261026"
HOST="13.228.218.141"
SOURCE="13.214.67.164/32"
DOMAIN="clip.ioant.com"
ZONE="ZA5AXUHB7ZXC6"
KEY=Path.home()/".ssh/ioant-lightsail-20261026"
def run(args,timeout=25,input=None):
 p=subprocess.run(args,input=input,capture_output=True,text=True,timeout=timeout)
 if p.returncode:raise RuntimeError(p.stderr.strip()[-500:] or "command failed")
 return p.stdout.strip()
def aws(service,action,*args):
 return json.loads(run([AWS,"--profile","hedydev-sg","--region","ap-southeast-1","--no-cli-pager",service,action,*args,"--output","json"],25))
def ls(action,*args):return aws("lightsail",action,"--instance-name",NAME,*args)
def emit(k,v):print(k,json.dumps(v,ensure_ascii=False),flush=True)
def rules():return ls("get-instance-port-states")["portStates"]
def canon(rows):return sorted(json.dumps({k:sorted(v) if isinstance(v,list) else v for k,v in row.items()},sort_keys=True) for row in rows)
def allowed(rows):return any(r.get("protocol")=="tcp" and r.get("fromPort")==22 and r.get("toPort")==22 and SOURCE in r.get("cidrs",[]) for r in rows)
style="/* CLIP_PRO_STYLE_V1 */\n:root{--pro-ink:#ffebB8;--pro-muted:#f5e8ff;--pro-edge:#d4ad61;--pro-gradient:linear-gradient(135deg,#3b1f66,#5e388f)}\n.links a.pro-entry,.button.pro-entry,.pro .state{background:var(--pro-gradient);color:var(--pro-ink);border:1px solid var(--pro-edge);border-radius:9px;padding:6px 12px;font-weight:650;white-space:nowrap;text-decoration:none;display:inline-flex;align-items:center;gap:4px}\n.links a.pro-entry:hover,.button.pro-entry:hover{color:var(--pro-ink);filter:brightness(1.12);text-decoration:none}\n.links a.pro-entry:focus-visible,.button.pro-entry:focus-visible{outline:3px solid #9675cd;outline-offset:3px}\n.card.pro{background:linear-gradient(145deg,#f8f3ff,#eee3fa);border-color:#cbb4de}\n.card.pro .state{white-space:normal}\n"
assert AWS and KEY.is_file()
instance=ls("get-instance")["instance"]
assert instance["publicIpAddress"]==HOST and instance["privateIpAddress"]=="172.26.3.123" and instance["state"]["name"]=="running" and instance["isStaticIp"]
zone=aws("route53","get-hosted-zone","--id",ZONE)["HostedZone"]
assert zone["Name"]=="ioant.com." and not zone["Config"]["PrivateZone"]
def dns_records():
 return aws("route53","list-resource-record-sets","--hosted-zone-id",ZONE,"--query","ResourceRecordSets[?Name=='clip.ioant.com.']")
assert dns_records()==[{"Name":DOMAIN+".","Type":"A","TTL":300,"ResourceRecords":[{"Value":HOST}]}],"Existing Clip DNS does not match"
assert run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","8","https://checkip.amazonaws.com"])+"/32"==SOURCE
baseline=rules()
assert not allowed(baseline)
port=json.dumps({"fromPort":22,"toPort":22,"protocol":"tcp","cidrs":[SOURCE]})
attempted=False;installed=False
try:
 attempted=True
 ls("open-instance-public-ports","--port-info",port)
 for i in range(5):
  if allowed(rules()):break
  time.sleep(2)
 else:raise RuntimeError("Temporary CIDR not observed")
 emit("TEMP_CIDR_PRESENT",True)
 remote="import os,pathlib,subprocess,shutil,hashlib,re,fcntl,json,base64\nfrom concurrent.futures import ThreadPoolExecutor\nROOT=pathlib.Path(\"/srv/ioant-clip-website\")\nMAIN=pathlib.Path(\"/etc/caddy/Caddyfile\")\nSITE=pathlib.Path(\"/etc/caddy/clip-website.caddy\")\nDOMAIN=\"clip.ioant.com\"\nstyle=base64.b64decode(\"__EDITS__\").decode(\"utf-8\")\nimport re\n\ndef style_pro_html(html):\n    # Only replace existing pricing navigation labels, not legal/feature prose.\n    def nav(match):\n        block=match.group(0)\n        return re.sub(r'(<a\\b)([^>]*\\bhref=\"(?:/[^\"/]+)?/pricing\\.html\"[^>]*>)([^<]*)(</a>)', lambda m: (\n            m.group(1)+m.group(2)+m.group(3)+m.group(4) if 'class=\"pro-entry\"' in m.group(2) else\n            m.group(1)+' class=\"pro-entry\"'+m.group(2)+'💎 Pro'+m.group(4)), block)\n    html=re.sub(r'<(?:header|footer)\\b[^>]*>[\\s\\S]*?</(?:header|footer)>',nav,html)\n    # The pricing card is informational; do not invent a working purchase CTA.\n    html=re.sub(r'(<article class=\"card pro\">\\s*<span class=\"state\">)(?!💎 )',r'\\g<1>💎 ',html)\n    return html\n\ndef cmd(args,timeout=15):return subprocess.run(args,capture_output=True,timeout=timeout,check=True).stdout\nassert cmd([\"hostname\"]).decode().strip()==\"ip-172-26-3-123\"\nassert cmd([\"systemctl\",\"is-active\",\"caddy\"]).decode().strip()==\"active\"\nlock=open(\"/run/lock/ioant-clip-website.lock\",\"a\")\nfcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)\ncurrent=ROOT/\"current\"; releases=ROOT/\"releases\"\nassert ROOT.is_dir() and not ROOT.is_symlink() and releases.is_dir() and not releases.is_symlink()\nassert current.is_symlink()\nprevious=os.readlink(current)\nassert re.fullmatch(r\"releases/[a-zA-Z0-9._-]+\",previous) and \"..\" not in previous\nsrc=ROOT/previous\nassert src.is_dir() and not src.is_symlink()\nassert \"root * /srv/ioant-clip-website/current\" in SITE.read_text()\nconfig=(hashlib.sha256(MAIN.read_bytes()).digest(),hashlib.sha256(SITE.read_bytes()).digest())\ndef sha(data):return hashlib.sha256(data).hexdigest()\ndef hashes(root):\n result={}\n for p in root.rglob(\"*\"):\n  assert not p.is_symlink()\n  if p.is_file():result[str(p.relative_to(root))]=sha(p.read_bytes())\n return result\nbefore=hashes(src)\nchanges={}\ntargets=[]\nfor rel in before:\n if rel.endswith(\".html\") and (rel.count(\"/\")==0 or rel.split(\"/\")[0] in (\"zh-Hans\",\"zh-Hant\",\"ja\",\"ko\",\"guide\")):\n  data=(src/rel).read_bytes()\n  new=style_pro_html(data.decode(\"utf-8\")).encode(\"utf-8\")\n  if new!=data:changes[rel]=new\n  if b'class=\"pro-entry\"' in new:targets.append(rel)\nrel=\"assets/site.css\"\ndata=(src/rel).read_bytes()\nif b\"/* CLIP_PRO_STYLE_V1 */\" not in data:changes[rel]=data+b\"\\n\"+style.encode(\"utf-8\")\nelse:assert style.encode(\"utf-8\") in data\ntargets.append(rel)\nassert len(targets)>=40, \"Expected all localized website navigation pages\"\nedits=targets\nexpected={**before,**{k:sha(v) for k,v in changes.items()}}\ndef verify_origin():\n def check(rel):\n  data=cmd([\"curl\",\"--noproxy\",\"*\",\"-fsS\",\"--max-time\",\"8\",\"--resolve\",DOMAIN+\":443:127.0.0.1\",\"https://\"+DOMAIN+\"/\"+rel],12)\n  assert sha(data)==expected[rel],rel\n with ThreadPoolExecutor(max_workers=5) as ex:list(ex.map(check,edits))\nif changes:\n release_id=\"pro-style-\"+sha((previous+json.dumps({k:sha(v) for k,v in changes.items()},sort_keys=True)).encode())[:16]\n release=releases/release_id; pending=ROOT/(\".current-\"+release_id)\n assert not release.exists() and not pending.exists() and not pending.is_symlink()\n switched=False\n def activate(target):\n  pending.symlink_to(target,target_is_directory=True)\n  os.replace(pending,current)\n try:\n  shutil.copytree(src,release)\n  for rel,data in changes.items():(release/rel).write_bytes(data)\n  assert hashes(release)==expected\n  assert os.readlink(current)==previous\n  activate(\"releases/\"+release_id);switched=True\n  verify_origin()\n  assert config==(hashlib.sha256(MAIN.read_bytes()).digest(),hashlib.sha256(SITE.read_bytes()).digest())\n except BaseException:\n  if switched:\n   assert os.readlink(current)==\"releases/\"+release_id\n   activate(previous)\n  raise\nelse:verify_origin()\nprint(\"PRO_STYLE_FILES_CHANGED\",len(changes),\"UNCHANGED_FILES\",len(before)-len(changes),flush=True)\nprint(\"SITE_PRICING_PASS \"+json.dumps({k:expected[k] for k in edits},sort_keys=True),flush=True)\n".replace("__EDITS__",base64.b64encode(style.encode()).decode("ascii"))
 out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=10","-i",str(KEY),"ubuntu@"+HOST,"sudo","-n","python3","-"],100,input=remote)
 print(out,flush=True)
 line=next(line for line in out.splitlines() if line.startswith("SITE_PRICING_PASS "))
 hashes=json.loads(line.split(" ",1)[1])
 assert len(hashes)>=40
 installed=True
finally:
 if attempted:
  if allowed(rules()):ls("close-instance-public-ports","--port-info",port)
  for i in range(5):
   after=rules()
   if not allowed(after):break
   time.sleep(2)
  emit("TEMP_CIDR_REMOVED",not allowed(after))
  emit("FIREWALL_BASELINE_MATCH",canon(after)==canon(baseline))
  if canon(after)!=canon(baseline):raise RuntimeError("Firewall baseline mismatch")
assert installed



def verify_public(item):
 rel,digest=item
 p=subprocess.run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","10","-H","Cache-Control: no-cache","https://"+DOMAIN+"/"+rel],capture_output=True,check=True,timeout=15)
 assert hashlib.sha256(p.stdout).hexdigest()==digest,"Public pricing mismatch: "+rel
 assert (b"/* CLIP_PRO_STYLE_V1 */" if rel.endswith(".css") else "💎 Pro".encode()) in p.stdout
 print("PUBLIC_PRO_STYLE_PASS",rel,flush=True)

from concurrent.futures import ThreadPoolExecutor
with ThreadPoolExecutor(max_workers=5) as pool: list(pool.map(verify_public,hashes.items()))
