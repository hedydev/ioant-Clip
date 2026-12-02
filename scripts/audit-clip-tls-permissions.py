#!/usr/bin/env python3
"""Audit Clip TLS over verified Dev SSH with temporary source allowlist."""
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
    remote=r"""import json,subprocess,pathlib,os,stat
def cmd(a,timeout=12):
 p=subprocess.run(a,capture_output=True,text=True,timeout=timeout)
 return p.returncode,p.stdout.strip(),p.stderr.strip()
def emit(k,v):print(k,json.dumps(v,ensure_ascii=False))
print("HOST",cmd(["hostname"])[1])
print("CADDY",cmd(["systemctl","is-active","caddy"])[1])
print("SERVICE_IDENTITY",cmd(["systemctl","show","caddy","-p","User","-p","Group","-p","MainPID"])[1])
code=r'''
import os,stat,pathlib,json,pwd,grp,subprocess
base=pathlib.Path("/var/lib/caddy/.local/share/caddy")
user="caddy"
uid=pwd.getpwnam(user).pw_uid
gid=pwd.getpwnam(user).pw_gid
def access(p,flag):
 return subprocess.run(["runuser","-u",user,"--","test",flag,str(p)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0
def info(p):
 if not p.exists():return {"path":str(p),"exists":False}
 st=p.lstat()
 return {"path":str(p),"uid":st.st_uid,"gid":st.st_gid,"mode":oct(stat.S_IMODE(st.st_mode)),"symlink":p.is_symlink(),"read":access(p,"-r"),"write":access(p,"-w"),"traverse":access(p,"-x") if p.is_dir() else None}
print("CADDY_UID_GID",uid,gid)
for p in [pathlib.Path("/var/lib/caddy"),pathlib.Path("/var/lib/caddy/.local"),pathlib.Path("/var/lib/caddy/.local/share"),base,base/"acme",base/"certificates",base/"locks",base/"ocsp"]:
 print("STORAGE_PATH",json.dumps(info(p)))
acme=base/"acme"
if acme.is_dir() and not acme.is_symlink():
 for p in sorted(acme.iterdir()):
  if p.name not in ["acme-v02.api.letsencrypt.org-directory","acme-staging-v02.api.letsencrypt.org-directory","acme.zerossl.com-v2-dv90"]:continue
  print("ISSUER_DIR",json.dumps(info(p)))
  if p.is_dir() and not p.is_symlink():
   rows=[]
   for directory,dirs,files in os.walk(p,followlinks=False):
    for name in dirs+files:
     q=pathlib.Path(directory)/name
     row=info(q)
     if row.get("uid")!=uid or not row.get("read") or not row.get("write") or row.get("traverse") is False:
      row["path"]=str(q.relative_to(p))
      rows.append(row)
   print("ISSUER_PERMISSION_MISMATCH",p.name,json.dumps(rows[:30]))
'''
rc,out,err=cmd(["sudo","-n","python3","-c",code],25)
print(out)
if rc:raise RuntimeError(err[:300])
"""
    for target in [HOST,"net.ioant.com"]:
        try:
            # Preserve existing SSH proxy configuration and known-host verification.
            out=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=8","-i",str(KEY),"ubuntu@"+target,"python3 - <<'PY'\n"+remote+"\nPY" ],70)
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
print("CLIP_TLS_PERMISSION_AUDIT_COMPLETE")
