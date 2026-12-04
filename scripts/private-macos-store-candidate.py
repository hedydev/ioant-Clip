#!/usr/bin/env python3
"""Private local production export acceptance; not an ILS job or publication."""
import os
import pathlib
import subprocess
import tempfile
import json
from store_signing_preflight import local_signing_plan
ROOT=pathlib.Path(__file__).resolve().parents[1]
TEAM="64RS366WKG"
os.chdir(ROOT)
head=subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip()
assert not subprocess.check_output(["git","status","--porcelain"],text=True).strip()
parent=pathlib.Path.home()/"Library/Caches/ioant-Clip-StoreCandidates"
parent.mkdir(parents=True,exist_ok=True,mode=0o700)
platform="macos"
plan=local_signing_plan(TEAM,platform)
out=pathlib.Path(tempfile.mkdtemp(prefix=platform+"-"+head[:8]+"-",dir=parent))
lane=platform+"-appstore"
env=os.environ.copy()
for k in list(env):
    if k.startswith("ILS_") or k=="LOCALSERVICE_TOKEN_FILE": env.pop(k,None)
env.update({"ILS_PROJECT_ID":"ioant-clip","ILS_PLATFORM":platform,"ILS_ARCHITECTURE":"arm64",
            "ILS_LANE":lane,"ILS_ENVIRONMENT":"Production","ILS_PUBLISH_MODE":"artifact-only",
            "ILS_OUTPUT_DIR":str(out),"ILS_GIT_COMMIT":head,"ILS_APPLE_TEAM_ID":TEAM,
            "ILS_APPLE_SIGNING_IDENTITY":plan["identity"],"PYTHONDONTWRITEBYTECODE":"1"})
print("PRIVATE_CANDIDATE_OUTPUT",out,flush=True)
print("PRIVATE_CANDIDATE_COMMIT",head,flush=True)
subprocess.run(["/bin/bash","scripts/ils-build-store-candidate.sh",lane],env=env,check=True)
result=json.loads((out/"ils-result.json").read_text())
assert result["lane"]==lane and result["environment"]=="Production" and result["status"]=="succeeded"
print("PRIVATE_CANDIDATE_VERIFIED",json.dumps(result),flush=True)
