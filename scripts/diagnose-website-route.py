#!/usr/bin/env python3
"""Read-only Dev SSH routing diagnostics. Do not print credentials or unrelated configuration."""
import subprocess, json, ipaddress, shutil, os
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
def run(args,timeout=12):
    try:
        p=subprocess.run(args,capture_output=True,text=True,timeout=timeout)
        return p.returncode,p.stdout.strip(),p.stderr.strip()
    except (OSError,subprocess.TimeoutExpired) as e:return 1,"",str(e)
def emit(k,v):print(k,json.dumps(v,ensure_ascii=False),flush=True)
host="13.228.218.141"
def ipcheck(mode):
    args=["/usr/bin/curl","--silent","--show-error","--fail","--connect-timeout","5","--max-time","8"]
    if mode=="direct":args+=["--noproxy","*"]
    if mode=="existing_socks":args+=["--proxy","socks5h://127.0.0.1:7897"]
    rc,out,err=run(args+["https://checkip.amazonaws.com"],10)
    try:
        ip=ipaddress.ip_address(out)
        return {"mode":mode,"ipv4":str(ip) if ip.version==4 and ip.is_global else None}
    except ValueError:return {"mode":mode,"available":False}
with ThreadPoolExecutor(max_workers=3) as pool:
    for info in pool.map(ipcheck,["direct","environment","existing_socks"]):emit("EGRESS",info)
for name in [host,"net.ioant.com","ioant-dev","dev","ioant-ls-dev","lightsail-dev"]:
    rc,out,err=run(["/usr/bin/ssh","-G","ubuntu@"+name],5)
    if rc:continue
    opts=dict(line.split(" ",1) for line in out.splitlines() if " " in line)
    if name in [host,"net.ioant.com"] or opts.get("hostname")!=name:
        emit("SSH_ROUTE",{"host":name,"destination":opts.get("hostname"),"port":opts.get("port"),"proxyConfigured":opts.get("proxycommand","none")!="none" or opts.get("proxyjump","none")!="none"})
ts=next((p for p in (shutil.which("tailscale"),"/opt/homebrew/bin/tailscale","/Applications/Tailscale.app/Contents/MacOS/Tailscale") if p and os.access(p,os.X_OK)),None)
if ts:
    rc,out,err=run([ts,"status","--json"],8)
    try:
        data=json.loads(out)
        peers=[{"hostname":p.get("HostName"),"addresses":p.get("TailscaleIPs",[]),"online":p.get("Online")} for p in (data.get("Peer") or {}).values() if p.get("HostName","").lower() in ("ip-172-26-3-123","ioant-ls-dev-20261026","ioant-dev","ioant-ls-dev","lightsail-dev")]
        emit("DEV_TAILSCALE",{"valid":True,"peers":peers})
    except (ValueError,TypeError):emit("DEV_TAILSCALE",{"valid":False,"reason":"CLI did not return JSON"})
else:emit("DEV_TAILSCALE",{"valid":False,"reason":"CLI not found"})
for name in [host,"net.ioant.com"]:
    rc,out,err=run(["/usr/bin/ssh-keygen","-F",name],4)
    emit("KNOWN_HOST",{"host":name,"present":rc==0 and bool(out)})
emit("READONLY_COMPLETE",True)
