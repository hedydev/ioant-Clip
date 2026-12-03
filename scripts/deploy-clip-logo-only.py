#!/usr/bin/env python3
"""Replace only the live Clip brand SVG if it differs from the canonical native artwork."""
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
root=Path(__file__).resolve().parents[1]
logo=(root/"Website/assets/clip.svg").read_bytes()
assert logo==(root/"Resources/AppIcons/ioant-clip.svg").read_bytes(),"Website artwork differs from native"
expected=hashlib.sha256(logo).hexdigest()
def public_logo():
 p=subprocess.run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","10","-H","Cache-Control: no-cache","https://"+DOMAIN+"/assets/clip.svg"],capture_output=True,check=True,timeout=15)
 return hashlib.sha256(p.stdout).hexdigest()
if public_logo()==expected:
 print("PUBLIC_WEBSITE_LOGO_ALREADY_CURRENT",expected,flush=True)
 sys.exit(0)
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
 remote="import os,pathlib,subprocess,shutil,hashlib,re,fcntl,json,base64\nROOT=pathlib.Path(\"/srv/ioant-clip-website\")\nMAIN=pathlib.Path(\"/etc/caddy/Caddyfile\")\nSITE=pathlib.Path(\"/etc/caddy/clip-website.caddy\")\nDOMAIN=\"clip.ioant.com\"\ndata=base64.b64decode(\"__LOGO__\")\ndigest=hashlib.sha256(data).hexdigest()\ndef cmd(args,timeout=15):\n p=subprocess.run(args,capture_output=True,timeout=timeout,check=True)\n return p.stdout\nassert cmd([\"hostname\"]).decode().strip()==\"ip-172-26-3-123\"\nassert cmd([\"systemctl\",\"is-active\",\"caddy\"]).decode().strip()==\"active\"\nlock=open(\"/run/lock/ioant-clip-website.lock\",\"a\")\nfcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)\ncurrent=ROOT/\"current\"; releases=ROOT/\"releases\"\nassert ROOT.is_dir() and not ROOT.is_symlink() and releases.is_dir() and not releases.is_symlink()\nassert current.is_symlink()\nprevious=os.readlink(current)\nassert re.fullmatch(r\"releases/[a-zA-Z0-9._-]+\",previous) and \"..\" not in previous\nsrc=ROOT/previous\nassert src.is_dir() and not src.is_symlink() and (src/\"index.html\").is_file()\nassert \"root * /srv/ioant-clip-website/current\" in SITE.read_text()\nconfig=(hashlib.sha256(MAIN.read_bytes()).digest(),hashlib.sha256(SITE.read_bytes()).digest())\nasset=\"assets/clip.svg\"\ndef hashes(root):\n result={}\n for p in root.rglob(\"*\"):\n  assert not p.is_symlink(),\"Unexpected symlink\"\n  if p.is_file():result[str(p.relative_to(root))]=hashlib.sha256(p.read_bytes()).hexdigest()\n return result\nbefore=hashes(src)\nassert asset in before\ndef verify_origin():\n body=cmd([\"curl\",\"--noproxy\",\"*\",\"-fsS\",\"--max-time\",\"8\",\"--resolve\",DOMAIN+\":443:127.0.0.1\",\"https://\"+DOMAIN+\"/\"+asset])\n assert hashlib.sha256(body).hexdigest()==digest\nif before[asset]==digest:\n verify_origin()\n print(\"LOGO_ALREADY_CURRENT\",flush=True)\nelse:\n release_id=\"logo-\"+hashlib.sha256((previous+digest).encode()).hexdigest()[:16]\n release=releases/release_id; pending=ROOT/(\".current-\"+release_id)\n assert not release.exists() and not pending.exists() and not pending.is_symlink()\n switched=False\n def activate(target):\n  pending.symlink_to(target,target_is_directory=True)\n  os.replace(pending,current)\n try:\n  shutil.copytree(src,release)\n  (release/asset).write_bytes(data)\n  assert hashes(release)=={**before,asset:digest}\n  assert os.readlink(current)==previous\n  activate(\"releases/\"+release_id);switched=True\n  verify_origin()\n  assert config==(hashlib.sha256(MAIN.read_bytes()).digest(),hashlib.sha256(SITE.read_bytes()).digest())\n  print(\"ONLY_LOGO_CHANGED\",True,\"UNCHANGED_FILES\",len(before)-1,flush=True)\n except BaseException:\n  if switched:\n   assert os.readlink(current)==\"releases/\"+release_id\n   activate(previous)\n  raise\nprint(\"SITE_LOGO_PASS \"+digest,flush=True)\n".replace("__LOGO__", base64.b64encode(logo).decode("ascii"))
 out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=10","-i",str(KEY),"ubuntu@"+HOST,"sudo","-n","python3","-"],100,input=remote)
 print(out,flush=True)
 match=re.search(r"SITE_LOGO_PASS ([0-9a-f]{64})",out)
 assert match,"Origin did not confirm logo"
 logo_digest=match[1]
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


assert public_logo()==logo_digest==expected,"Public logo not verified"
print("PUBLIC_WEBSITE_LOGO_PASS",expected,flush=True)
