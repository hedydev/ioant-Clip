#!/usr/bin/env python3
"""Atomic update of existing Clip static website; no DNS or Caddy configuration changes."""
import os, json, subprocess, shutil, time, sys, hashlib, base64, ipaddress, urllib.request
from pathlib import Path
AWS=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
NAME="ioant-ls-dev-20261026"
HOST="13.228.218.141"
SOURCE="13.214.67.164/32"
DOMAIN="clip.ioant.com"
ZONE="ZA5AXUHB7ZXC6"
KEY=Path.home()/".ssh/ioant-lightsail-20261026"
DIGEST="a40e1ba718d3ef7f11f7ac0a673d915a06d1e47598c155fa9bd9803b328e84a7"
PACKAGE=Path(__file__).resolve().parents[1]/"Website/dist/clip-website.zip"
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
assert AWS and KEY.is_file() and PACKAGE.is_file()
data=PACKAGE.read_bytes()
assert hashlib.sha256(data).hexdigest()==DIGEST,"Package differs from accepted artifact"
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
 remote="import base64,hashlib,io,os,pathlib,stat,subprocess,zipfile,fcntl,concurrent.futures,shutil\nROOT=pathlib.Path(\"/srv/ioant-clip-website\")\nMAIN=pathlib.Path(\"/etc/caddy/Caddyfile\")\nSITE=pathlib.Path(\"/etc/caddy/clip-website.caddy\")\nDOMAIN=\"clip.ioant.com\"\nDIGEST=\"__DIGEST__\"\nPREVIOUS=\"9cac718913831ead\"\nZIP=base64.b64decode(\"__ZIP__\")\ndef cmd(args,timeout=15):\n p=subprocess.run(args,capture_output=True,timeout=timeout)\n if p.returncode:raise RuntimeError(p.stderr.decode(\"utf-8\",\"replace\")[-250:])\n return p.stdout\nassert cmd([\"hostname\"]).decode().strip()==\"ip-172-26-3-123\"\nassert cmd([\"systemctl\",\"is-active\",\"caddy\"]).decode().strip()==\"active\"\nassert hashlib.sha256(ZIP).hexdigest()==DIGEST\nlock=open(\"/run/lock/ioant-clip-website.lock\",\"a\")\nfcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)\ncurrent=ROOT/\"current\"; releases=ROOT/\"releases\"\nassert ROOT.is_dir() and not ROOT.is_symlink() and releases.is_dir() and not releases.is_symlink()\nassert current.is_symlink() and os.readlink(current)==\"releases/\"+PREVIOUS\nassert (releases/PREVIOUS/\"index.html\").is_file()\nassert \"root * /srv/ioant-clip-website/current\" in SITE.read_text()\nmain_hash=hashlib.sha256(MAIN.read_bytes()).hexdigest()\nsite_hash=hashlib.sha256(SITE.read_bytes()).hexdigest()\nfiles={}\nwith zipfile.ZipFile(io.BytesIO(ZIP)) as z:\n for info in z.infolist():\n  if info.is_dir():continue\n  parts=pathlib.PurePosixPath(info.filename).parts\n  assert len(parts)>=2 and parts[0]==\"clip-website\" and \"..\" not in parts and not info.filename.startswith(\"/\") and not stat.S_ISLNK(info.external_attr>>16)\n  rel=pathlib.PurePosixPath(*parts[1:])\n  assert str(rel) not in files and rel.suffix in (\".html\",\".css\",\".svg\",\".json\",\".xml\",\".txt\")\n  files[str(rel)]=z.read(info)\nassert len(files)==47\nassert all(f\"{loc}/{page}.html\" in files for loc in (\"zh-Hans\",\"zh-Hant\",\"ja\",\"ko\") for page in (\"index\",\"privacy\",\"support\",\"terms\",\"changelog\",\"pricing\",\"downloads\"))\nrelease=releases/DIGEST[:16]\npending=ROOT/(\".current-\"+DIGEST[:16])\nassert not release.exists() and not release.is_symlink() and not pending.exists() and not pending.is_symlink()\ndef activate(target):\n pending.symlink_to(\"releases/\"+target,target_is_directory=True)\n os.replace(pending,current)\ndef check(item):\n rel,data=item\n path=\"/\"+rel\n if rel==\"index.html\":path=\"/\"\n elif rel.endswith(\"/index.html\"):path=path[:-len(\"index.html\")]\n body=cmd([\"curl\",\"--noproxy\",\"*\",\"-fsS\",\"--max-time\",\"8\",\"--resolve\",DOMAIN+\":443:127.0.0.1\",\"https://\"+DOMAIN+path],10)\n assert hashlib.sha256(body).digest()==hashlib.sha256(data).digest(), \"Content mismatch: \"+path\nswitched=False\ntry:\n release.mkdir(mode=0o755)\n for rel,data in files.items():\n  p=release/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data);p.chmod(0o644)\n assert os.readlink(current)==\"releases/\"+PREVIOUS\n activate(DIGEST[:16]);switched=True\n with concurrent.futures.ThreadPoolExecutor(max_workers=6) as ex:list(ex.map(check,files.items()))\n assert hashlib.sha256(MAIN.read_bytes()).hexdigest()==main_hash and hashlib.sha256(SITE.read_bytes()).hexdigest()==site_hash\n print(\"SITE_UPDATE_PASS\",DIGEST,flush=True)\n print(\"ORIGIN_FILES_MATCH\",len(files),flush=True)\n print(\"PREVIOUS_RELEASE_PRESERVED\",PREVIOUS,flush=True)\n print(\"CADDY_CONFIG_UNCHANGED\",True,flush=True)\nexcept BaseException:\n if switched:\n  assert os.readlink(current)==\"releases/\"+DIGEST[:16]\n  activate(PREVIOUS)\n  print(\"PREVIOUS_RELEASE_RESTORED\",flush=True)\n raise\n"
 remote=remote.replace("__DIGEST__",DIGEST).replace("__ZIP__",base64.b64encode(data).decode("ascii"))
 out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=10","-i",str(KEY),"ubuntu@"+HOST,"sudo","-n","python3","-"],100,input=remote)
 print(out,flush=True)
 assert "SITE_UPDATE_PASS "+DIGEST in out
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

# Verify the public URL without disabling TLS verification, comparing all bytes.
import zipfile
from concurrent.futures import ThreadPoolExecutor
with zipfile.ZipFile(PACKAGE) as z:
 expected={n[len("clip-website/"):]:hashlib.sha256(z.read(n)).hexdigest() for n in z.namelist() if not n.endswith("/")}
def check(item):
 rel,digest=item
 path="/"+rel
 if rel=="index.html":path="/"
 elif rel.endswith("/index.html"):path=path[:-len("index.html")]
 p=subprocess.run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","10","https://"+DOMAIN+path],capture_output=True,timeout=12)
 return p.returncode==0 and hashlib.sha256(p.stdout).hexdigest()==digest
with ThreadPoolExecutor(max_workers=8) as ex:
 matches=list(ex.map(check,expected.items()))
emit("PUBLIC_FILES_MATCH",sum(matches))
assert all(matches),"Updated origin passed; public check incomplete"
print("PUBLIC_WEBSITE_UPDATE_PASS")
