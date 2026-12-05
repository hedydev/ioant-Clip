#!/usr/bin/env python3
"""Read-only Clip website privacy audit. Never reads visitor log bodies or changes server/network settings."""
import json, os, pathlib, re, shutil, socket, subprocess
AWS=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
assert AWS,"AWS CLI unavailable"
key=pathlib.Path.home()/".ssh/ioant-lightsail-20261026"
assert key.is_file(),"Existing deployment identity unavailable"
def run(argv,timeout=25,input=None):
    return subprocess.run(argv,input=input,capture_output=True,text=True,timeout=timeout)
r=run([AWS,"--profile","hedydev-sg","--region","ap-southeast-1","--no-cli-pager","lightsail","get-instance","--instance-name","ioant-ls-dev-20261026","--query","instance.{name:name,publicIp:publicIpAddress,privateIp:privateIpAddress,state:state.name,isStaticIp:isStaticIp}","--output","json"],30)
if r.returncode:
    err=r.stderr.lower()
    codes=re.findall(r"\(([A-Za-z][A-Za-z0-9._-]{0,80})\) when calling",r.stderr)
    category="unknown"
    if "expired" in err or "sso session" in err: category="expired_credentials"
    elif "unable to locate credentials" in err or "profile" in err and "could not be found" in err: category="credentials_missing"
    elif "accessdenied" in err or "not authorized" in err: category="permission_denied"
    elif "could not connect" in err or "timeout" in err or "ssl" in err: category="network"
    print("CLIP_AWS_INVENTORY_FAILED",category,"aws_error_code="+(codes[0] if codes else "unknown"),flush=True)
    sts=run([AWS,"--profile","hedydev-sg","--region","ap-southeast-1","--no-cli-pager","sts","get-caller-identity","--query","Account","--output","text"],20)
    print("CLIP_AWS_STS_IDENTITY_VERIFIED",sts.returncode==0,flush=True)
    raise SystemExit("AWS read-only inventory failed; no SSH or configuration changes")
v=json.loads(r.stdout)
assert v=={"name":"ioant-ls-dev-20261026","publicIp":"13.228.218.141","privateIp":"172.26.3.123","state":"running","isStaticIp":True},"Deployment target no longer matches verified identity"
remote=r'''
import json, pathlib, subprocess, urllib.request, os
DOMAIN="clip.ioant.com"
def emit(k,v):print(k,json.dumps(v,sort_keys=True),flush=True)
def cmd(args):
 p=subprocess.run(args,capture_output=True,text=True,timeout=15)
 if p.returncode:raise RuntimeError("read-only command failed: "+args[0])
 return p.stdout.strip()
assert cmd(["hostname"])=="ip-172-26-3-123"
assert cmd(["systemctl","is-active","caddy"])=="active"
def clip_summary(cfg):
 matches=[]
 for name,s in cfg.get("apps",{}).get("http",{}).get("servers",{}).items():
  found=[]
  def walk(node):
   if isinstance(node,dict):
    for match in node.get("match",[]):
     if isinstance(match,dict) and DOMAIN in match.get("host",[]):
      found.append(node)
    for x in node.values():walk(x)
   elif isinstance(node,list):
    for x in node:walk(x)
  walk(s.get("routes",[]))
  if not found:continue
  log=s.get("logs")
  explicit=False; excluded=False; default=False
  if isinstance(log,dict):
   explicit=DOMAIN in (log.get("logger_names") or {})
   excluded=DOMAIN in (log.get("skip_hosts") or [])
   default=not bool(log.get("skip_unmapped_hosts"))
  handlers=[]
  def inspect(n):
   if isinstance(n,dict):
    if isinstance(n.get("handler"),str):handlers.append(n["handler"])
    for x in n.values():inspect(x)
   elif isinstance(n,list):
    for x in n:inspect(x)
  for n in found:inspect(n)
  matches.append({"matching_routes":len(found),"access_log_configured":isinstance(log,dict),"explicit_clip_logger":explicit,"clip_skip_host":excluded,"log_unmapped_hosts":default,"route_handlers":sorted(set(handlers)),"access_logging_possible":isinstance(log,dict) and not excluded and (explicit or default)})
 return matches
disk=json.loads(cmd(["caddy","adapt","--config","/etc/caddy/Caddyfile","--adapter","caddyfile"]))
disk_rows=clip_summary(disk)
emit("CLIP_DISK_CONFIG",disk_rows)
assert len(disk_rows)==1,"exact Clip route not uniquely found"
# Local read-only management GET, no network exposure and no returned config printed.
try:
 opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
 with opener.open("http://127.0.0.1:2019/config/",timeout=5) as response:
  raw=response.read(4*1024*1024+1)
  assert len(raw)<=4*1024*1024
  live=json.loads(raw)
 live_rows=clip_summary(live)
 emit("CLIP_LIVE_CONFIG",live_rows)
 emit("CLIP_DISK_LIVE_SUMMARY_MATCH",live_rows==disk_rows)
except Exception as e:
 emit("CLIP_LIVE_CONFIG_UNVERIFIED",type(e).__name__)
# Only inspect static site code, not request logs or user data.
root=pathlib.Path("/srv/ioant-clip-website/current").resolve(strict=True)
assert str(root).startswith("/srv/ioant-clip-website/releases/")
files=[p for p in root.rglob("*") if p.is_file() and p.suffix in (".html",".js")]
assert 0<len(files)<=300
patterns=("googletagmanager.com","google-analytics.com","gtag(","analytics.js","mixpanel","segment.com/analytics","connect.facebook.net","plausible.io/js","hotjar","sentry.io","amplitude.com")
hits=0
for p in files:
 if p.stat().st_size>1024*1024:raise RuntimeError("site source too large")
 text=p.read_text(errors="replace").lower()
 hits+=sum(x in text for x in patterns)
emit("CLIP_STATIC_TRACKING_SIGNATURE_COUNT",hits)
emit("CLIP_STATIC_PAGE_COUNT",len(files))
print("READ_ONLY: no visitor logs, request payloads or secrets read; provider logs and support retention still require separate evidence.",flush=True)
'''
# The established Dev hostname may have a different SSH ProxyCommand than
# the raw IP. Use it only if its DNS still resolves exclusively to this instance.
targets=[v["publicIp"]]
try:
    addresses={r[4][0] for r in socket.getaddrinfo("net.ioant.com",22,socket.AF_INET,socket.SOCK_STREAM)}
    if addresses=={v["publicIp"]}:targets.append("net.ioant.com")
except socket.gaierror:
    pass
for target in targets:
    p=run(["/usr/bin/ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes","-o","IdentitiesOnly=yes","-o","ConnectTimeout=8","-i",str(key),"ubuntu@"+target,"sudo","-n","python3","-"],35,input=remote)
    if p.returncode==0:
        print("CLIP_PRIVACY_VERIFIED_SSH_TARGET",target,flush=True)
        print(p.stdout,flush=True)
        break
    print("CLIP_PRIVACY_HOST_READ_FAILED",target,p.returncode,p.stderr.strip()[-300:],flush=True)
else:
    raise SystemExit("Existing SSH routes unavailable; no firewall or configuration changes attempted")
