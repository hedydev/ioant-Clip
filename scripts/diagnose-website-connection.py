#!/usr/bin/env python3
"""Read-only AWS profile and Dev SSH route diagnosis; never print credentials."""
from pathlib import Path
import subprocess, shutil, os, json, socket, sys

aws=next((p for p in (shutil.which("aws"),"/opt/homebrew/bin/aws","/usr/local/bin/aws") if p and os.access(p,os.X_OK)),None)
expected="761948847297"
region="ap-southeast-1"
instance="ioant-ls-dev-20261026"
def run(args,timeout=15):
    try:
        p=subprocess.run(args,capture_output=True,text=True,timeout=timeout)
        return p.returncode,p.stdout,p.stderr
    except (OSError,subprocess.TimeoutExpired) as e:
        return 1,"",str(e)
def emit(k,v): print(k,json.dumps(v,ensure_ascii=False),flush=True)
valid=[]
if aws:
    rc,out,err=run([aws,"configure","list-profiles"])
    profiles=out.splitlines() if rc==0 else []
    emit("EXPECTED_PROFILE_EXISTS","hedydev-sg" in profiles)
    emit("DEFAULT_PROFILE_EXISTS","default" in profiles)
    for profile in ("hedydev-sg","default"):
        rc,out,err=run([aws,"--profile",profile,"--region",region,"--no-cli-pager","sts","get-caller-identity","--output","json"])
        same=False
        if rc==0:
            same=json.loads(out).get("Account")==expected
            if same:valid.append(profile)
        emit("PROFILE_AUTH",{"profile":profile,"valid":rc==0,"expected_account":same,"error":err.strip()[:200] if rc else None})
    if valid:
        profile=valid[0]
        rc,out,err=run([aws,"--profile",profile,"--region",region,"--no-cli-pager","lightsail","get-instance","--instance-name",instance,"--query","instance.{name:name,publicIp:publicIpAddress,privateIp:privateIpAddress,state:state.name}","--output","json"])
        emit("DEV_INSTANCE",json.loads(out) if not rc else {"error":err.strip()[:250]})
        rc,out,err=run([aws,"--profile",profile,"--region",region,"--no-cli-pager","lightsail","get-instance-port-states","--instance-name",instance,"--query","portStates[].{from:fromPort,to:toPort,protocol:protocol,state:state,cidrs:cidrs}","--output","json"])
        emit("DEV_PORTS",json.loads(out) if not rc else {"error":err.strip()[:200]})
        rc,out,err=run([aws,"--profile",profile,"--region",region,"--no-cli-pager","route53","list-resource-record-sets","--hosted-zone-id","ZA5AXUHB7ZXC6","--query","ResourceRecordSets[?Name=='clip.ioant.com.']","--output","json"])
        emit("CLIP_DNS",json.loads(out) if not rc else {"error":err.strip()[:200]})
else:emit("AWS_CLI",False)
# Inspect only candidate Dev routes; never print unrelated peers or SSH configuration.
for host in ("ioant-dev","ioant-ls-dev","lightsail-dev","dev"):
    rc,out,err=run(["/usr/bin/ssh","-G",host],5)
    if rc==0:
        options=dict(line.split(" ",1) for line in out.splitlines() if " " in line)
        dest=options.get("hostname")
        if dest and dest!=host:
            emit("SSH_ALIAS_CANDIDATE",{"alias":host,"hostname":dest,"port":options.get("port"),"user":options.get("user")})
tailscale=next((p for p in (shutil.which("tailscale"),"/opt/homebrew/bin/tailscale","/Applications/Tailscale.app/Contents/MacOS/Tailscale") if p and os.access(p,os.X_OK)),None)
if tailscale:
    rc,out,err=run([tailscale,"status","--json"],8)
    peers=[]
    if rc==0:
        for p in (json.loads(out).get("Peer") or {}).values():
            name=p.get("HostName","").lower()
            if name in ("ip-172-26-3-123","ioant-ls-dev-20261026","ioant-dev","ioant-ls-dev","lightsail-dev"):
                peers.append({"hostname":p.get("HostName"),"addresses":p.get("TailscaleIPs",[]),"online":p.get("Online")})
    emit("DEV_TAILSCALE_CANDIDATES",peers)
else:emit("TAILSCALE_CLI",False)
emit("AUDIT_COMPLETE",True)
