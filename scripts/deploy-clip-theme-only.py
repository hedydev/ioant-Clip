#!/usr/bin/env python3
"""Recolor only the live Clip website styles. Preserve the exact current content and other assets."""
import os, json, subprocess, shutil, time, sys, hashlib, re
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
 remote="import os, pathlib, subprocess, shutil, hashlib, re, fcntl, json, stat\nROOT=pathlib.Path(\"/srv/ioant-clip-website\")\nMAIN=pathlib.Path(\"/etc/caddy/Caddyfile\")\nSITE=pathlib.Path(\"/etc/caddy/clip-website.caddy\")\nDOMAIN=\"clip.ioant.com\"\ndef cmd(args,timeout=15):\n    p=subprocess.run(args,capture_output=True,timeout=timeout)\n    if p.returncode: raise RuntimeError(p.stderr.decode(\"utf-8\",\"replace\")[-300:])\n    return p.stdout\n\"\"\"Only recolor recognized theme hex values in CSS and HTML style blocks.\"\"\"\nimport re\nPALETTE={\n  \"#f8faf9\": \"#faf8fd\",\n  \"#f3f6f4\": \"#f4f0fa\",\n  \"#20372d\": \"#332941\",\n  \"#516159\": \"#5c5369\",\n  \"#6b7a72\": \"#756b82\",\n  \"#e3eae6\": \"#e7e1ef\",\n  \"#eaf2ed\": \"#eee8f8\",\n  \"#367851\": \"#6c4aa1\",\n  \"#315844\": \"#573a87\",\n  \"#a6b4a9\": \"#b9a9ce\",\n  \"#dce8e0\": \"#e0d5ef\",\n  \"#31563d\": \"#63438e\",\n  \"#e7f0e5\": \"#eee7f9\",\n  \"#dfe8e2\": \"#e4dbee\",\n  \"#34684f\": \"#6c4aa1\",\n  \"#d4ded8\": \"#dcd2e8\",\n  \"#315442\": \"#5e4386\",\n  \"#eef5f0\": \"#f1ebfa\",\n  \"#f0f6f2\": \"#f0eaf9\",\n  \"#f2f6f3\": \"#f4f0fa\",\n  \"#617169\": \"#6c6278\",\n  \"#467e62\": \"#6c4aa1\",\n  \"#19221e\": \"#282431\",\n  \"#222e28\": \"#302a3a\",\n  \"#e5ede8\": \"#eeebf5\",\n  \"#b4c3ba\": \"#c4bbd0\",\n  \"#3a4940\": \"#494052\",\n  \"#9dceb0\": \"#c9b2f0\",\n  \"#293a31\": \"#3b304d\",\n  \"#f9f4e7\": \"#faf8fd\",\n  \"#2463b5\": \"#6c4aa1\",\n  \"#e8f0ff\": \"#eee8f8\",\n  \"#8cbcff\": \"#c9b2f0\",\n  \"#263c56\": \"#3b304d\"\n}\ndef recolor_css(source):\n    return re.sub(r\"#[0-9a-fA-F]{6}\\b\",lambda m:PALETTE.get(m[0].lower(),m[0]),source)\ndef recolor_html(source):\n    source=re.sub(r\"<style\\b[^>]*>.*?</style>\",lambda m:recolor_css(m[0]),source,flags=re.S)\n    return re.sub(r'(<meta\\b[^>]*name=\"theme-color\"[^>]*content=\")(#[0-9a-fA-F]{6})(\")',lambda m:m[1]+recolor_css(m[2])+m[3],source)\n\nassert cmd([\"hostname\"]).decode().strip()==\"ip-172-26-3-123\"\nassert cmd([\"systemctl\",\"is-active\",\"caddy\"]).decode().strip()==\"active\"\nlock=open(\"/run/lock/ioant-clip-website.lock\",\"a\")\nfcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)\ncurrent=ROOT/\"current\"; releases=ROOT/\"releases\"\nassert ROOT.is_dir() and not ROOT.is_symlink() and releases.is_dir() and not releases.is_symlink()\nassert current.is_symlink()\nprevious=os.readlink(current)\nassert re.fullmatch(r\"releases/[a-zA-Z0-9._-]+\",previous) and \"..\" not in previous\nsrc=ROOT/previous\nassert src.is_dir() and not src.is_symlink() and (src/\"index.html\").is_file()\nassert \"root * /srv/ioant-clip-website/current\" in SITE.read_text()\nconfig=(hashlib.sha256(MAIN.read_bytes()).digest(),hashlib.sha256(SITE.read_bytes()).digest())\nfiles={}\nchanges={}\nfor path in src.rglob(\"*\"):\n    assert not path.is_symlink(), \"Unexpected symlink in live site\"\n    if not path.is_file(): continue\n    rel=str(path.relative_to(src))\n    data=path.read_bytes()\n    files[rel]=hashlib.sha256(data).hexdigest()\n    if path.suffix in (\".css\",\".html\"):\n        before=data.decode(\"utf-8\")\n        after=(recolor_css if path.suffix==\".css\" else recolor_html)(before)\n        if before!=after:\n            changes[rel]=after.encode(\"utf-8\")\nif not changes:\n    print(\"THEME_ALREADY_CURRENT\",flush=True)\n    assert \"#6c4aa1\" in (src/\"assets/site.css\").read_text()\n    print(\"SITE_THEME_PASS \"+hashlib.sha256((src/\"assets/site.css\").read_bytes()).hexdigest(),flush=True)\n    raise SystemExit(0)\ndigest=hashlib.sha256((previous+json.dumps({k:hashlib.sha256(v).hexdigest() for k,v in changes.items()},sort_keys=True)).encode()).hexdigest()[:16]\nrelease=releases/(\"purple-\"+digest)\npending=ROOT/(\".current-purple-\"+digest)\nassert not release.exists() and not pending.exists()\nswitched=False\ndef activate(target):\n    pending.symlink_to(target,target_is_directory=True)\n    os.replace(pending,current)\ntry:\n    shutil.copytree(src,release)\n    for rel,data in changes.items():\n        (release/rel).write_bytes(data)\n    actual={str(p.relative_to(release)):hashlib.sha256(p.read_bytes()).hexdigest() for p in release.rglob(\"*\") if p.is_file()}\n    expected={**files,**{k:hashlib.sha256(v).hexdigest() for k,v in changes.items()}}\n    assert actual==expected, \"Unrelated site asset changed\"\n    assert os.readlink(current)==previous\n    activate(\"releases/\"+release.name);switched=True\n    from concurrent.futures import ThreadPoolExecutor\n    def check(rel):\n        route=\"/\"+rel\n        if route.endswith(\"/index.html\"): route=route[:-len(\"index.html\")]\n        body=cmd([\"curl\",\"--noproxy\",\"*\",\"-fsS\",\"--max-time\",\"8\",\"--resolve\",DOMAIN+\":443:127.0.0.1\",\"https://\"+DOMAIN+route],10)\n        assert hashlib.sha256(body).hexdigest()==expected[rel],rel\n    with ThreadPoolExecutor(max_workers=6) as ex:list(ex.map(check,sorted(changes)))\n    assert config==(hashlib.sha256(MAIN.read_bytes()).digest(),hashlib.sha256(SITE.read_bytes()).digest())\n    print(\"STYLE_FILES_CHANGED\",len(changes),\"UNCHANGED_FILES\",len(files)-len(changes),flush=True)\n    print(\"WEBSITE_CONTENT_UNCHANGED\",True,flush=True)\n    print(\"PREVIOUS_RELEASE_PRESERVED\",previous,flush=True)\n    print(\"SITE_THEME_PASS \"+expected[\"assets/site.css\"],flush=True)\nexcept BaseException:\n    if switched:\n        assert os.readlink(current)==\"releases/\"+release.name\n        activate(previous)\n        print(\"PREVIOUS_RELEASE_RESTORED\",flush=True)\n    raise\n"
 out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=10","-i",str(KEY),"ubuntu@"+HOST,"sudo","-n","python3","-"],100,input=remote)
 print(out,flush=True)
 match=re.search(r"SITE_THEME_PASS ([0-9a-f]{64})",out)
 assert match,"Origin did not confirm theme"
 css_digest=match[1]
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


# curl text mode strips final line breaks, so verify bytes with the raw response.
p=subprocess.run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","10","https://"+DOMAIN+"/assets/site.css"],capture_output=True,check=True,timeout=15)
assert hashlib.sha256(p.stdout).hexdigest()==css_digest,"Public CSS not yet verified"
print("PUBLIC_WEBSITE_THEME_PASS",flush=True)
