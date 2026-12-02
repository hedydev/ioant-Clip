#!/usr/bin/env python3
"""Read-only preflight for the approved Clip website deployment target."""
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys

AWS = next((p for p in (shutil.which("aws"), "/opt/homebrew/bin/aws", "/usr/local/bin/aws", str(Path.home() / ".local/bin/aws")) if p and os.access(p, os.X_OK)), None)
if not AWS:
    sys.exit("BLOCKED: AWS CLI not available in standard installation paths")
PROFILE = "hedydev-sg"
REGION = "ap-southeast-1"
INSTANCE = "ioant-ls-dev-20261026"
DOMAIN = "clip.ioant.com"
EXPECTED_IP = "13.228.218.141"
ZONE = "ZA5AXUHB7ZXC6"
KEY = Path.home() / ".ssh/ioant-lightsail-20261026"

def run(args, timeout=20):
    try:
        p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except (OSError, subprocess.TimeoutExpired) as error:
        return 1, "", str(error)

def aws(*args):
    rc, out, err = run([AWS, "--profile", PROFILE, "--region", REGION, "--no-cli-pager", *args, "--output", "json"], 25)
    if rc:
        print("AWS_READ_FAILED", args[0], args[1], err.strip()[:350])
        return None
    return json.loads(out)

def emit(key, val):
    print(key, json.dumps(val, ensure_ascii=False, sort_keys=True), flush=True)

instance = aws("lightsail", "get-instance", "--instance-name", INSTANCE,
               "--query", "instance.{name:name,publicIp:publicIpAddress,privateIp:privateIpAddress,state:state.name,zone:location.availabilityZone,isStaticIp:isStaticIp}")
emit("INSTANCE", instance)
if not instance or instance.get("name") != INSTANCE or instance.get("publicIp") != EXPECTED_IP or instance.get("state") != "running":
    sys.exit("BLOCKED: Dev instance identity/state not verified")
ports = aws("lightsail", "get-instance-port-states", "--instance-name", INSTANCE,
            "--query", "portStates[].{from:fromPort,to:toPort,protocol:protocol,state:state,cidrs:cidrs,ipv6:ipv6Cidrs}")
emit("LIGHTSAIL_PORT_STATES", ports)
zone = aws("route53", "get-hosted-zone", "--id", ZONE, "--query", "HostedZone.{name:Name,private:Config.PrivateZone}")
emit("ZONE", zone)
if zone and zone.get("name") == "ioant.com." and not zone.get("private"):
    records = aws("route53", "list-resource-record-sets", "--hosted-zone-id", ZONE,
                  "--query", "ResourceRecordSets[?Name=='clip.ioant.com.'].[Name,Type,TTL,ResourceRecords,AliasTarget]")
    emit("CLIP_DNS_RECORDS", records)
else:
    emit("DNS_ZONE_NOT_VERIFIED", True)
try:
    resolved = sorted(set(x[4][0] for x in socket.getaddrinfo(DOMAIN, 443)))
except socket.gaierror:
    resolved = []
emit("DNS_RESOLUTION", resolved)
if not KEY.is_file():
    sys.exit("BLOCKED: expected Dev SSH identity is not present")
remote = r"""
import json, os, subprocess, pathlib
def run(args):
    p=subprocess.run(args, capture_output=True,text=True,timeout=15)
    return p.returncode,p.stdout,p.stderr
def emit(k,v): print(k,json.dumps(v,sort_keys=True))
emit("CADDY_ACTIVE",run(["systemctl","is-active","caddy"])[1].strip())
emit("SUDO_NONINTERACTIVE",run(["sudo","-n","true"])[0]==0)
rc,out,err=run(["sudo","-n","caddy","adapt","--config","/etc/caddy/Caddyfile","--adapter","caddyfile"])
if rc:
    emit("CADDY_CONFIG_READ",False)
else:
    cfg=json.loads(out)
    matches=[]
    def scan(node):
        if isinstance(node,dict):
            host=[]
            for m in node.get("match",[]) or []:
                if isinstance(m,dict):host+=m.get("host",[])
            if host:
                matches.append({"hosts":host,"clipMatch": any(h=="clip.ioant.com" or h=="*.ioant.com" for h in host)})
            for v in node.values():scan(v)
        elif isinstance(node,list):
            for v in node:scan(v)
    scan(cfg.get("apps",{}).get("http",{}).get("servers",{}))
    emit("CADDY_ROUTES",matches)
    emit("CADDY_CONFIG_READ",True)
rc,out,err=run(["sudo","-n","cat","/etc/caddy/Caddyfile"])
if not rc:
    imports=[line.strip() for line in out.splitlines() if line.strip().startswith("import ")]
    emit("CADDY_IMPORTS",imports)
emit("CLIP_ROOT_EXISTS",pathlib.Path("/srv/ioant-clip-website").exists())
emit("CLIP_SITE_DIR_EXISTS",pathlib.Path("/etc/caddy/sites.d").is_dir())
emit("CADDY_BIN",pathlib.Path("/usr/bin/caddy").exists())
"""
rc,out,err=run(["ssh","-o","BatchMode=yes","-o","StrictHostKeyChecking=yes",
                "-o","IdentitiesOnly=yes","-o","ConnectTimeout=8",
                "-i",str(KEY),f"ubuntu@{EXPECTED_IP}","python3 - <<'PY'\n"+remote+"\nPY"],40)
if rc:
    print("SSH_READ_FAILED",err.strip()[:400])
    sys.exit("BLOCKED: existing Dev SSH route failed; no configuration was changed")
print(out.strip())
print("PREFLIGHT_READ_ONLY_COMPLETE")
