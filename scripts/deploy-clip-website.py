#!/usr/bin/env python3
"""First public deployment to the verified Dev instance; scoped DNS create and firewall cleanup."""
import os, json, subprocess, shutil, time, sys, hashlib, base64, ipaddress, urllib.request
from pathlib import Path
AWS=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
NAME="ioant-ls-dev-20261026"
HOST="13.228.218.141"
SOURCE="13.214.67.164/32"
DOMAIN="clip.ioant.com"
ZONE="ZA5AXUHB7ZXC6"
KEY=Path.home()/".ssh/ioant-lightsail-20261026"
DIGEST="972fbc6441f670c196c84dcb75411ef55ba6559d33f6805e024de5a96233f890"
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
assert dns_records()==[],"Existing Clip DNS record; stop rather than overwrite"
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
 remote="import base64, hashlib, io, json, os, pathlib, shutil, stat, subprocess, tempfile, zipfile, fcntl\nROOT=pathlib.Path(\"/srv/ioant-clip-website\")\nMAIN=pathlib.Path(\"/etc/caddy/Caddyfile\")\nSITE=pathlib.Path(\"/etc/caddy/clip-website.caddy\")\nDOMAIN=\"clip.ioant.com\"\nDIGEST=\"__DIGEST__\"\nZIP=base64.b64decode(\"__ZIP__\")\ndef cmd(args,timeout=20):\n p=subprocess.run(args,capture_output=True,text=True,timeout=timeout)\n if p.returncode:raise RuntimeError(args[0]+\" failed: \"+p.stderr.strip()[-500:])\n return p.stdout\ndef atomic(path, data, mode):\n fd,tmp=tempfile.mkstemp(prefix=\".\"+path.name+\".\",dir=path.parent)\n try:\n  with os.fdopen(fd,\"wb\") as f:f.write(data);f.flush();os.fsync(f.fileno())\n  os.chmod(tmp,mode)\n  os.replace(tmp,path)\n finally:\n  if os.path.exists(tmp):os.unlink(tmp)\ndef hosts():\n cfg=json.loads(cmd([\"caddy\",\"adapt\",\"--config\",str(MAIN),\"--adapter\",\"caddyfile\"]))\n names=set()\n def walk(x):\n  if isinstance(x,dict):\n   for m in x.get(\"match\",[]) or []:\n    if isinstance(m,dict):names.update(m.get(\"host\",[]))\n   for v in x.values():walk(v)\n  elif isinstance(x,list):\n   for v in x:walk(v)\n walk(cfg.get(\"apps\",{}).get(\"http\",{}))\n return names\nassert cmd([\"hostname\"]).strip()==\"ip-172-26-3-123\"\nassert cmd([\"systemctl\",\"is-active\",\"caddy\"]).strip()==\"active\"\nassert hashlib.sha256(ZIP).hexdigest()==DIGEST\nlock=open(\"/run/lock/ioant-clip-website.lock\",\"a\")\nfcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)\nassert not ROOT.exists() and not ROOT.is_symlink() and not SITE.exists() and not SITE.is_symlink(), \"Existing Clip installation; do not replace\"\nold=MAIN.read_bytes(); mode=stat.S_IMODE(MAIN.stat().st_mode)\nbefore=hosts()\nassert DOMAIN not in before and \"*.ioant.com\" not in before\nassert {\"account.net.ioant.com\",\"case78.ioant.com\",\"net.ioant.com\",\"relay.net.ioant.com\"}.issubset(before)\nfiles={}\nwith zipfile.ZipFile(io.BytesIO(ZIP)) as z:\n for info in z.infolist():\n  if info.is_dir():continue\n  parts=pathlib.PurePosixPath(info.filename).parts\n  assert len(parts)>=2 and parts[0]==\"clip-website\" and \"..\" not in parts and not info.filename.startswith(\"/\") and not stat.S_ISLNK(info.external_attr>>16)\n  rel=pathlib.PurePosixPath(*parts[1:])\n  assert str(rel) not in files and rel.suffix in (\".html\",\".css\",\".svg\",\".json\",\".xml\",\".txt\")\n  files[str(rel)]=z.read(info)\nassert len(files)==31 and {\"index.html\",\"pricing.html\",\"downloads.html\",\"zh-Hans/index.html\",\"sitemap.xml\",\"robots.txt\"}.issubset(files)\nrelease=ROOT/\"releases\"/DIGEST[:16]\ncfg=(DOMAIN+\" {\\n    root * /srv/ioant-clip-website/current\\n    encode zstd gzip\\n    header X-Content-Type-Options nosniff\\n    header Referrer-Policy strict-origin-when-cross-origin\\n    file_server\\n}\\n\").encode()\nnew=old.rstrip(b\"\\n\")+b\"\\n\\n# ioant-Clip static website\\nimport /etc/caddy/clip-website.caddy\\n\"\nbackup=MAIN.parent/(\"Caddyfile.pre-clip-\"+hashlib.sha256(old).hexdigest()[:16])\ncreated_root=False;created_site=False;changed_main=False\ntry:\n ROOT.mkdir(mode=0o755);created_root=True\n release.mkdir(parents=True,mode=0o755)\n for rel,data in files.items():\n  p=release/rel;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data);p.chmod(0o644)\n (ROOT/\"current\").symlink_to(\"releases/\"+DIGEST[:16],target_is_directory=True)\n if not backup.exists():\n  with backup.open(\"xb\") as f:f.write(old)\n  backup.chmod(mode)\n else:assert backup.read_bytes()==old\n assert MAIN.read_bytes()==old,\"Caddy changed concurrently\"\n with SITE.open(\"xb\") as f:f.write(cfg)\n created_site=True;SITE.chmod(0o644)\n atomic(MAIN,new,mode);changed_main=True\n assert hosts()==before|{DOMAIN},\"Existing host routing changed\"\n cmd([\"caddy\",\"validate\",\"--config\",str(MAIN),\"--adapter\",\"caddyfile\"],30)\n cmd([\"systemctl\",\"reload\",\"caddy\"],30)\n assert cmd([\"systemctl\",\"is-active\",\"caddy\"]).strip()==\"active\"\n print(\"SITE_INSTALL_PASS\",DIGEST,flush=True)\n print(\"PRESERVED_CADDY_HOSTS\",json.dumps(sorted(before)),flush=True)\n print(\"CADDY_BACKUP\",str(backup),flush=True)\nexcept BaseException:\n if changed_main:\n  if MAIN.read_bytes()!=new:raise RuntimeError(\"Concurrent Caddy change; manual recovery required\")\n  atomic(MAIN,old,mode)\n  cmd([\"systemctl\",\"reload\",\"caddy\"],30)\n if created_site:SITE.unlink()\n if created_root:shutil.rmtree(ROOT)\n print(\"SITE_INSTALL_ROLLBACK_COMPLETE\",flush=True)\n raise\n"
 remote=remote.replace("__DIGEST__",DIGEST).replace("__ZIP__",base64.b64encode(data).decode("ascii"))
 out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=10","-i",str(KEY),"ubuntu@"+HOST,"sudo","-n","python3","-"],100,input=remote)
 print(out,flush=True)
 assert "SITE_INSTALL_PASS "+DIGEST in out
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
# CREATE is deliberately not UPSERT: preserve any concurrent DNS change.
record={"Name":DOMAIN+".","Type":"A","TTL":300,"ResourceRecords":[{"Value":HOST}]}
assert dns_records()==[]
change=aws("route53","change-resource-record-sets","--hosted-zone-id",ZONE,"--change-batch",json.dumps({"Comment":"ioant-Clip website first deployment","Changes":[{"Action":"CREATE","ResourceRecordSet":record}]}))["ChangeInfo"]
emit("DNS_CHANGE",{"id":change["Id"],"status":change["Status"]})
assert dns_records()==[record]
emit("DNS_RECORD_VERIFIED",True)
# Public verification uses standard certificate validation (never -k).
paths=["/","/zh-Hans/","/zh-Hant/","/ja/","/ko/","/pricing.html","/downloads.html","/privacy.html","/sitemap.xml"]
for i in range(6):
 try:
  body=run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","7","https://"+DOMAIN+"/"],10)
  assert "ioant Clip" in body
  break
 except (RuntimeError,subprocess.TimeoutExpired,AssertionError):
  if i==5:
   emit("HTTPS_PENDING",True);sys.exit("Site installed and DNS created; public HTTPS not yet verified")
  time.sleep(5)
for path in paths:
 body=run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","8","https://"+DOMAIN+path],10)
 assert body
 emit("HTTPS_PASS",path)
print("PUBLIC_WEBSITE_DEPLOY_PASS",flush=True)
