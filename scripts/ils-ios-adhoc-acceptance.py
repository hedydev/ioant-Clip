#!/usr/bin/env python3
"""Operator-requested ILS Ad Hoc build; verify exact job, signing metadata and OTA."""
import datetime
import importlib.util
import json
from pathlib import Path
import plistlib
import subprocess
import time
import urllib.parse
import urllib.request

ROOT=Path(__file__).resolve().parents[1]
ILS=Path.home()/"Documents/workspace/ioant-localservice"
URL="http://127.0.0.1:8787"
PROJECT="ioant-clip"
BASE="https://ota.ioant.com"
HEAD=subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip()
assert not subprocess.check_output(["git","status","--porcelain"],cwd=ROOT,text=True).strip()
spec=importlib.util.spec_from_file_location("ils_import",ILS/"scripts/import-ils-project.py")
mod=importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
token=(ILS/".localservice/admin-token").read_text().strip()
assert len(token)>=32
def api(method,path,body=None):
    return mod.api(URL,token,method,path,body) if body is not None else mod.api(URL,token,method,path)
def emit(key,value):
    print(key+"="+json.dumps(value,ensure_ascii=False),flush=True)
source=api("GET","/api/projects/"+PROJECT+"/build-source")
assert source["path"]==str(ROOT) and source["branch"]=="main" and source["head"]==HEAD
profile=next(p for p in api("GET","/api/projects/"+PROJECT+"/release-profiles") if p["id"]=="ios-adhoc")
assert profile["lane"]=="ios-adhoc" and profile["platform"]=="ios" and profile["architecture"]=="arm64" and profile["channel"]=="dev"
assert profile["build_command"]=="bash scripts/ils-build-ios.sh --adhoc" and profile.get("apple_team_id")
path="/api/projects/"+PROJECT
jobs=api("GET",path+"/builds")
assert not any(j["status"]=="running" for j in jobs),"Existing Clip build running; do not repeat"
emit("ILS_BUILD_REQUEST",{"profile":"ios-adhoc","source":HEAD})
job=api("POST",path+"/builds",{"profile":"ios-adhoc"})
jobid=job["id"]
emit("ILS_JOB_ID",jobid)
assert job["commit"]==HEAD and job["lane"]=="ios-adhoc"
deadline=time.monotonic()+1200
last=None
while time.monotonic()<deadline:
    state=next((j for j in api("GET",path+"/builds") if j["id"]==jobid),None)
    if state:
        stage=(state.get("status"),state.get("stage"),state.get("stage_state"))
        if stage!=last:
            emit("ILS_STAGE",stage);last=stage
        if state["status"]!="running":
            emit("ILS_TERMINAL",{"status":state["status"],"error":state.get("error",""),"release_ids":state.get("release_ids",[])})
            if state["status"]!="succeeded":
                log=ILS/".localservice/builds"/jobid/"build.log"
                if log.is_file():
                    print(log.read_text(errors="replace")[-3500:],flush=True)
                raise SystemExit(1)
            break
    time.sleep(5)
else:
    raise SystemExit("ILS_JOB_STILL_RUNNING; inspect exact job ID; do not repeat")
result=state.get("result") or {}
assert result.get("lane")=="ios-adhoc" and result.get("platform")=="ios"
release_ids=state.get("release_ids") or []
assert len(release_ids)==1
release_id=release_ids[0]
def selected():
    return next(r for r in api("GET",path+"/releases") if r["id"]==release_id)
r=selected()
i=r.get("ios") or {}
assert r["platform"]=="ios" and r["delivery"]=="artifact"
assert str(r["build"])==str(result["build"]) and r["version"]==result["version"]
assert i.get("profile_type")=="ad-hoc" and i.get("device_count",0)>0
assert datetime.datetime.fromisoformat(i["expires_at"].replace("Z","+00:00"))>datetime.datetime.now(datetime.timezone.utc)
emit("SIGNED_IPA",{"version":r["version"],"build":r["build"],"bundle_id":r["bundle_id"],"device_count":i["device_count"],"expires_at":i["expires_at"],"size":r["size"],"sha256":result.get("sha256")})
ota=r.get("ota") or {}
if ota.get("status")!="synced":
    emit("OTA_NOT_READY",{"status":ota.get("status"),"release_id":release_id})
    raise SystemExit("Signed IPA published locally, OTA not verified; reconcile this release, not a new build")
manifest=BASE+"/releases/"+PROJECT+"/"+release_id+"/manifest.plist"
ipa=BASE+"/releases/"+PROJECT+"/"+release_id+"/app.ipa"
assert ota.get("manifest_url")==manifest and ota.get("artifact_url")==ipa
parsed=urllib.parse.urlsplit(r.get("install_url",""))
q=urllib.parse.parse_qs(parsed.query)
assert parsed.scheme=="itms-services" and q.get("url")==[manifest] and q.get("action")==["download-manifest"]
with urllib.request.urlopen(manifest,timeout=20) as response:
    doc=plistlib.loads(response.read(1024*1024))
item=doc["items"][0]
assert item["metadata"]["bundle-identifier"]==r["bundle_id"] and str(item["metadata"]["bundle-version"])==str(r["build"])
assert any(x.get("kind")=="software-package" and x.get("url")==ipa for x in item["assets"])
with urllib.request.urlopen(urllib.request.Request(ipa,headers={"Range":"bytes=0-0"}),timeout=20) as response:
    assert response.status==206 and len(response.read(2))==1
    assert response.headers.get("Content-Range","").rsplit("/",1)[-1]==str(r["size"])
emit("OTA_INSTALL_READY",{"release_id":release_id,"install_url":r["install_url"],"manifest_url":manifest,"ipa_url":ipa})
