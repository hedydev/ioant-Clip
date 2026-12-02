#!/usr/bin/env python3
"""Validate the public update manifest. Never publish or invent release entries."""
import json, pathlib, re, subprocess, sys
from urllib.parse import urlsplit

ENDPOINT = "https://clip.ioant.com/updates.json"
LOCALES = {"en", "zh-Hans", "zh-Hant", "ja", "ko"}
PUBLIC = {"mac-app-store", "ios-app-store", "mac-direct"}
def require(condition, message):
    if not condition:
        raise ValueError(message)
def numeric_version(v):
    return isinstance(v,str) and bool(re.fullmatch(r"[0-9]{1,7}(\.[0-9]{1,7}){0,2}",v)) and all(int(x)<=1000000 for x in v.split("."))
def validate(data):
    require(len(data)<=128*1024,"Oversized feed")
    doc=json.loads(data)
    require(type(doc) is dict and type(doc.get("schemaVersion")) is int and doc["schemaVersion"]==1,"Invalid schema")
    releases=doc.get("releases")
    require(type(releases) is list and len(releases)<=3,"Invalid public release array")
    channels=set()
    for r in releases:
        channel=r["channel"]
        require(channel in PUBLIC and channel not in channels,"Internal, unknown or duplicate public channel")
        channels.add(channel)
        require(numeric_version(r["version"]) and numeric_version(r["minimumOS"]),"Invalid version")
        require(type(r["build"]) is int and 0<r["build"]<=2**63-1,"Invalid build")
        url=urlsplit(r["url"])
        require(url.scheme=="https" and url.username is None and url.password is None and url.port in (None,443),"Unsafe destination")
        if channel in ("mac-app-store","ios-app-store"):
            require(url.hostname=="apps.apple.com" and any(re.fullmatch(r"id[0-9]+",x) for x in url.path.split("/")),"Invalid App Store URL")
        else:
            require(url.hostname=="clip.ioant.com" and bool(url.path.strip("/")),"Invalid official Mac download URL")
        notes=r["notes"]
        require(type(notes) is dict and set(notes)==LOCALES,"Missing localized notes")
        require(all(type(v) is list and 1<=len(v)<=12 and all(type(s) is str and 1<=len(s)<=500 and s.strip() for s in v) for v in notes.values()),"Invalid notes")
    return len(releases)
def selftest():
    valid={"channel":"mac-app-store","version":"0.2.0","build":2,"minimumOS":"14.0","url":"https://apps.apple.com/app/id123","notes":{x:["Fixture only"] for x in LOCALES}}
    def data(items):return json.dumps({"schemaVersion":1,"releases":items}).encode()
    require(validate(data([]))==0 and validate(data([valid]))==1,"Valid fixtures rejected")
    for records in [[dict(valid,channel="macos-test")],[valid,valid],[dict(valid,url="http://apps.apple.com/app/id123")],[dict(valid,url="https://apps.apple.com/")],[dict(valid,url="https://user@apps.apple.com/app/id123")],[dict(valid,build=True)],[dict(valid,notes={"en":["x"]})]]:
        try:validate(data(records))
        except (ValueError,TypeError,KeyError):continue
        raise RuntimeError("Invalid fixture accepted")
    print("PUBLIC_UPDATE_FEED_CONTRACT_PASS")
if __name__=="__main__":
    selftest()
    if len(sys.argv)==2 and sys.argv[1]=="--public":
        local=(pathlib.Path(__file__).resolve().parents[1]/"Website/updates.json").read_bytes()
        response=subprocess.run(["/usr/bin/curl","--noproxy","*","--proto","=https","--max-time","15","--max-filesize","131072","--fail","--silent","--show-error","--write-out","\n%{http_code}",ENDPOINT],capture_output=True,check=True,timeout=20).stdout
        data,code=response.rsplit(b"\n",1)
        require(code==b"200","Feed did not return HTTP 200")
        require(data==local,"Public feed differs from checked-in manifest")
        print("PUBLIC_HTTPS_FEED_PASS",ENDPOINT,"releases",validate(data))
    elif len(sys.argv)==2:
        print("UPDATE_FEED_PASS",validate(pathlib.Path(sys.argv[1]).read_bytes()))
    else:raise SystemExit("Provide feed path or --public")
