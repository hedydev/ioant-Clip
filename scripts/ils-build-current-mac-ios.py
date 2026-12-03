#!/usr/bin/env python3
"""Submit exactly one Mac internal DMG and one registered-device iOS Ad Hoc build through ILS."""
import importlib.util, hashlib, json, subprocess, time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
ILS=Path.home()/"Documents/workspace/ioant-localservice"
URL="http://127.0.0.1:8787"
HEAD=subprocess.check_output(["git","rev-parse","HEAD"],cwd=ROOT,text=True).strip()
spec=importlib.util.spec_from_file_location("ils_import",ILS/"scripts/import-ils-project.py")
mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
token=(ILS/".localservice/admin-token").read_text().strip()
assert len(token)>=32
def api(method,path,payload=None):return mod.api(URL,token,method,"/api/projects/ioant-clip"+path,payload)
source=api("GET","/build-source")
assert source.get("path")==str(ROOT) and source.get("branch")=="main" and source.get("head")==HEAD,"Source binding differs from pinned HEAD"
profiles={p["id"]:p for p in api("GET","/release-profiles")}
for ident,platform,command in [("macos-test","macos","bash scripts/ils-build-macos.sh --test"),("ios-adhoc","ios","bash scripts/ils-build-ios.sh --adhoc")]:
 p=profiles[ident]
 assert p.get("lane")==ident and p.get("platform")==platform and p.get("architecture")=="arm64" and p.get("channel")=="dev" and p.get("build_command")==command,(ident,"Profile mismatch")
 assert p.get("environment","Development").lower() not in ("production","prod"),"Production not authorized"
def jobs():return api("GET","/builds")
def idle():assert not any(j.get("status") in ("running","pending","queued","accepted") for j in jobs()),"Another Clip ILS build is active"
def build(lane,endpoint,extension):
 idle()
 print("ILS_SUBMIT",lane,"head="+HEAD,flush=True)
 # A failed HTTP response is uncertain; stop rather than resubmit.
 job=api("POST",endpoint,{"profile":lane})
 ident=job["id"]
 print("ILS_JOB_ID",lane,ident,flush=True)
 assert job.get("lane")==lane and job.get("commit")==HEAD, "Job source or lane mismatch"
 deadline=time.monotonic()+1500
 previous=None
 while time.monotonic()<deadline:
  current=next((j for j in jobs() if j.get("id")==ident),None)
  if current:
   stage=(current.get("status"),current.get("stage"),current.get("stage_state"))
   if stage!=previous:
    print("ILS_JOB_STATE",lane,ident,stage,flush=True);previous=stage
   if stage[0] in ("succeeded","failed","canceled","cancelled"):
    if stage[0]!="succeeded":
     print("ILS_JOB_ERROR",lane,str(current.get("error",""))[:1000],flush=True)
     for name in ("build.log","output/xcodebuild.log","output/xcode-export.log"):
      p=ILS/".localservice/builds"/ident/name
      if p.is_file():
       print("LOG_TAIL",lane,name,p.read_text(errors="replace")[-3500:],flush=True)
     return False
    result=current.get("result") or {}
    print("ILS_RESULT",lane,json.dumps({k:result.get(k) for k in ("status","lane","version","build","distribution","sha256","artifact")},ensure_ascii=False),flush=True)
    assert result.get("lane")==lane and result.get("status")=="succeeded" and result.get("architecture")=="arm64", "Missing verified ILS result"
    artifact=Path(result["artifact"])
    if not artifact.is_absolute():artifact=ILS/".localservice/builds"/ident/"output"/artifact
    assert artifact.is_file() and artifact.suffix==extension
    digest=hashlib.sha256()
    with artifact.open("rb") as stream:
     for block in iter(lambda:stream.read(1024*1024),b""):digest.update(block)
    assert digest.hexdigest()==result.get("sha256")
    if extension==".dmg":
     subprocess.run(["/usr/bin/hdiutil","verify",str(artifact)],check=True,timeout=120)
     subprocess.run(["/usr/bin/codesign","--verify","--verbose=2",str(artifact)],check=True,timeout=30)
    else:
     subprocess.run(["/usr/bin/unzip","-tq",str(artifact)],check=True,timeout=120)
    print("ILS_ARTIFACT_PASS",lane,artifact.name,digest.hexdigest(),flush=True)
    return True
  time.sleep(8)
 raise SystemExit("ILS job still pending; reconcile exact printed job ID; do not replay")
mac=build("macos-test","/internal-builds",".dmg")
ios=build("ios-adhoc","/builds",".ipa")
print("ILS_BUILD_SUMMARY",json.dumps({"macos":mac,"ios":ios}),flush=True)
raise SystemExit(0 if mac and ios else 1)
