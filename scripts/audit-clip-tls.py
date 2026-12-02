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
    remote=r"""import json,subprocess,pathlib,re
def cmd(a,timeout=15):
 p=subprocess.run(a,capture_output=True,text=True,timeout=timeout)
 return p.returncode,p.stdout.strip(),p.stderr.strip()
def emit(k,v):print(k,json.dumps(v,ensure_ascii=False))
print("HOST",cmd(["hostname"])[1])
print("CADDY",cmd(["systemctl","is-active","caddy"])[1])
print("CLIP_SITE",cmd(["sudo","-n","cat","/etc/caddy/clip-website.caddy"])[1])
rc,out,err=cmd(["sudo","-n","caddy","adapt","--config","/etc/caddy/Caddyfile","--adapter","caddyfile"])
if rc==0:
 data=json.loads(out)
 for n,s in data.get("apps",{}).get("http",{}).get("servers",{}).items():
  emit("HTTP_SERVER",{"name":n,"listen":s.get("listen"),"automatic_https":s.get("automatic_https"),"tls_connection_policies":[{"match":p.get("match"),"certificate_selection_present":bool(p.get("certificate_selection"))} for p in s.get("tls_connection_policies",[])]})
 tls=data.get("apps",{}).get("tls",{})
 emit("TLS_AUTOMATION",[{ "subjects":p.get("subjects"),"issuers":[i.get("module") for i in p.get("issuers",[])],"on_demand":p.get("on_demand")} for p in tls.get("automation",{}).get("policies",[])])
 emit("TLS_CERT_LOAD_TYPES",list(tls.get("certificates",{}).keys()))
rc,out,err=cmd(["sudo","-n","journalctl","-u","caddy","--since","2026-12-02 08:49:00 UTC","--no-pager","-o","cat","-n","1500"],20)
lines=[]
for line in out.splitlines():
 if "clip.ioant.com" not in line:continue
 try:
  j=json.loads(line)
  lines.append({k:j[k] for k in ("level","ts","logger","msg","identifier","error","challenge_type","problem","attempt","retrying_in") if k in j})
 except ValueError:lines.append(line[:500])
emit("CLIP_LOGS",lines[-16:])
for args in [["getent","ahostsv4","clip.ioant.com"],["curl","-sS","--max-time","5","-I","http://clip.ioant.com/"],["curl","-sS","--max-time","5","-I","--resolve","clip.ioant.com:443:127.0.0.1","https://clip.ioant.com/"]]:
 rc,out,err=cmd(args,8);emit("PROBE",{"cmd":args[0],"target":args[-1],"exit":rc,"output":out[:450],"error":err[:350]})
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
print("CLIP_TLS_AUDIT_COMPLETE")
