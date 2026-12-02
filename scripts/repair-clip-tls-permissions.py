#!/usr/bin/env python3
"""Repair verified Caddy ACME storage ownership while preserving existing certificate files."""
import os, json, subprocess, shutil, time, sys, ipaddress
from pathlib import Path
AWS=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
NAME="ioant-ls-dev-20261026"
HOST="13.228.218.141"
SOURCE="13.214.67.164/32"
KEY=Path.home()/".ssh/ioant-lightsail-20261026"
def run(args,timeout=15):
    p=subprocess.run(args,capture_output=True,text=True,timeout=timeout)
    if p.returncode:raise RuntimeError(p.stderr.strip()[:400] or "command failed")
    return p.stdout.strip()
def aws(action,*args):
    return json.loads(run([AWS,"--profile","hedydev-sg","--region","ap-southeast-1","--no-cli-pager","lightsail",action,"--instance-name",NAME,*args,"--output","json"],25))
def emit(k,v):print(k,json.dumps(v,ensure_ascii=False),flush=True)
def rules():return aws("get-instance-port-states")["portStates"]
def canon(rows):
    return sorted(json.dumps({k:sorted(v) if isinstance(v,list) else v for k,v in row.items()},sort_keys=True) for row in rows)
def allowed(rows):
    return any(r.get("protocol")=="tcp" and r.get("fromPort")==22 and r.get("toPort")==22 and SOURCE in r.get("cidrs",[]) for r in rows)
assert AWS and KEY.is_file()
instance=aws("get-instance")["instance"]
assert instance["publicIpAddress"]==HOST and instance["privateIpAddress"]=="172.26.3.123" and instance["state"]["name"]=="running"
current=run(["/usr/bin/curl","--noproxy","*","-fsS","--max-time","8","https://checkip.amazonaws.com"])
assert str(ipaddress.ip_address(current))+"/32"==SOURCE
baseline=rules()
assert not allowed(baseline), "CIDR already present; do not alter existing rule"
assert not any(r.get("protocol") in ("tcp","all") and r.get("fromPort",99999)<=22<=r.get("toPort",0) and "0.0.0.0/0" in r.get("cidrs",[]) for r in baseline)
port=json.dumps({"fromPort":22,"toPort":22,"protocol":"tcp","cidrs":[SOURCE]})
attempted=False
success=False
try:
    attempted=True
    aws("open-instance-public-ports","--port-info",port)
    for i in range(5):
        if allowed(rules()):break
        time.sleep(2)
    else:raise RuntimeError("temporary CIDR was not observed")
    emit("TEMP_CIDR_PRESENT",True)
    remote=r"""import json,subprocess,pathlib
def cmd(a,timeout=20):
 p=subprocess.run(a,capture_output=True,text=True,timeout=timeout)
 if p.returncode:raise RuntimeError(p.stderr.strip()[:400])
 return p.stdout.strip()
print("HOST",cmd(["hostname"]))
print("CADDY",cmd(["systemctl","is-active","caddy"]))
code=r'''
import os,stat,pathlib,json,pwd,subprocess,hashlib
base=pathlib.Path("/var/lib/caddy/.local/share/caddy")
domain="clip.ioant.com"
user="caddy"
uid=pwd.getpwnam(user).pw_uid;gid=pwd.getpwnam(user).pw_gid
assert uid==999 and gid==988
def run(a,timeout=25):
 p=subprocess.run(a,capture_output=True,text=True,timeout=timeout)
 if p.returncode:raise RuntimeError(p.stderr.strip()[:500])
 return p.stdout
assert run(["systemctl","show","caddy","-p","User","--value"]).strip()==user
assert run(["systemctl","show","caddy","-p","Group","--value"]).strip()==user
main=pathlib.Path("/etc/caddy/Caddyfile")
site=pathlib.Path("/etc/caddy/clip-website.caddy")
assert site.is_file() and site.read_text().startswith(domain+" {")
cfg_hash=hashlib.sha256(main.read_bytes()).hexdigest()
site_hash=hashlib.sha256(site.read_bytes()).hexdigest()
def probe(host):
 p=subprocess.run(["curl","--noproxy","*","--silent","--show-error","--connect-timeout","3","--max-time","5","--resolve",host+":443:127.0.0.1","-o","/dev/null","-w","%{http_code}","https://"+host+"/"],capture_output=True,text=True,timeout=7)
 return {"tls_ok":p.returncode==0,"status":p.stdout.strip()}
others=["account.net.ioant.com","case78.ioant.com","net.ioant.com","relay.net.ioant.com"]
before={h:probe(h) for h in others}
print("OTHER_SITES_BEFORE",json.dumps(before),flush=True)
paths=[]
def add(p):
 if not p.exists():
  assert not p.is_symlink()
  return
 assert not p.is_symlink() and p.resolve()==p
 assert p.is_dir() or p.is_file()
 paths.append(p)
for p in [base/"acme",base/"certificates"]:add(p)
for issuer in ["acme-v02.api.letsencrypt.org-directory","acme-staging-v02.api.letsencrypt.org-directory"]:
 p=base/"acme"/issuer
 for q in [p,p/"challenge_tokens",p/"users"]:add(q)
 users=p/"users"
 if users.is_dir():
  for account in sorted(users.iterdir()):
   assert account.is_dir() and not account.is_symlink()
   add(account)
   for name in ["admin.key","admin.json"]:
    q=account/name
    if q.exists():
     assert q.is_file() and not q.is_symlink() and stat.S_IMODE(q.stat().st_mode)&0o077==0
     add(q)
 p=base/"certificates"/issuer
 add(p)
 clip=p/domain
 add(clip)
 if clip.is_dir():
  for q in clip.iterdir():
   assert q.name in [domain+".crt",domain+".key",domain+".json"]
   add(q)
# Preflight every path before changing metadata. Never read or emit private key contents.
for p in paths:
 s=p.stat()
 assert (s.st_uid,s.st_gid) in [(0,0),(uid,gid)],"unexpected owner"
 assert not p.is_file() or s.st_nlink==1
changed=[]
try:
 for p in paths:
  s=p.stat()
  if (s.st_uid,s.st_gid)==(0,0):
   os.chown(p,uid,gid,follow_symlinks=False)
   changed.append((p,s.st_uid,s.st_gid,stat.S_IMODE(s.st_mode)))
   assert stat.S_IMODE(p.stat().st_mode)==stat.S_IMODE(s.st_mode)
 for p in paths:
  for flag in (["-r","-w","-x"] if p.is_dir() else ["-r","-w"]):
   assert subprocess.run(["runuser","-u",user,"--","test",flag,str(p)]).returncode==0
except BaseException:
 for p,old_uid,old_gid,mode in reversed(changed):
  os.chown(p,old_uid,old_gid,follow_symlinks=False)
  os.chmod(p,mode)
 raise
print("ACME_OWNER_REPAIR_COUNT",len(changed),flush=True)
print("ACME_PRIVATE_KEY_MODES_PRESERVED",True,flush=True)
assert hashlib.sha256(main.read_bytes()).hexdigest()==cfg_hash
assert hashlib.sha256(site.read_bytes()).hexdigest()==site_hash
# Reload the identical config as the service user; do not run Caddy validation as root.
run(["runuser","-u",user,"--","caddy","reload","--force","--config",str(main),"--adapter","caddyfile"],30)
print("CADDY_RELOAD_PASS",True,flush=True)
assert run(["systemctl","is-active","caddy"]).strip()=="active"
after={h:probe(h) for h in others}
print("OTHER_SITES_AFTER",json.dumps(after),flush=True)
assert all(not before[h]["tls_ok"] or after[h]["tls_ok"] for h in others)
print("CONFIG_BYTES_UNCHANGED",hashlib.sha256(main.read_bytes()).hexdigest()==cfg_hash and hashlib.sha256(site.read_bytes()).hexdigest()==site_hash,flush=True)
print("CLIP_HTTPS_INITIAL",json.dumps(probe(domain)),flush=True)
'''
print(cmd(["sudo","-n","python3","-c",code],85))
"""
    for target in [HOST]:
        try:
            # Preserve existing SSH proxy configuration and known-host verification.
            out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=8","-i",str(KEY),"ubuntu@"+target,"python3 - <<'PY'\n"+remote+"\nPY" ],100)
            if "HOST ip-172-26-3-123" not in out:raise RuntimeError("remote hostname mismatch")
            emit("SSH_VERIFIED_TARGET",target)
            print(out,flush=True)
            success=True
            break
        except (RuntimeError,subprocess.TimeoutExpired) as e:emit("SSH_FAILED",{"target":target,"error":str(e)})
finally:
    if attempted:
        now=rules()
        if allowed(now):
            aws("close-instance-public-ports","--port-info",port)
        for i in range(5):
            after=rules()
            if not allowed(after):break
            time.sleep(2)
        emit("TEMP_CIDR_REMOVED",not allowed(after))
        emit("FIREWALL_BASELINE_MATCH",canon(after)==canon(baseline))
        if canon(after)!=canon(baseline):raise RuntimeError("Firewall baseline mismatch; inspect manually, never replace entire ruleset")
if not success:sys.exit("BLOCKED: SSH still unavailable")
print("CLIP_TLS_PERMISSION_REPAIR_COMPLETE")
