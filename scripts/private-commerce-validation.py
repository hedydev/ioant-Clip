#!/usr/bin/env python3
"""Private signed commerce-validation artifact. Never upload, install, publish or change Store metadata."""
import os, pathlib, subprocess, tempfile, json, sys
from store_signing_preflight import local_signing_plan
ROOT=pathlib.Path(__file__).resolve().parents[1]
os.chdir(ROOT)
if sys.argv[1:] not in (["ios"],["macos"]): raise SystemExit("explicit platform required")
platform=sys.argv[1]
head=subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip()
assert not subprocess.check_output(["git","status","--porcelain"],text=True).strip()
team="64RS366WKG"
plan=local_signing_plan(team,platform)
parent=pathlib.Path.home()/"Library/Caches/ioant-Clip-CommerceValidation"
parent.mkdir(mode=0o700,parents=True,exist_ok=True)
out=pathlib.Path(tempfile.mkdtemp(prefix=platform+"-"+head[:8]+"-",dir=parent))
lane=platform+"-appstore"
env={k:v for k,v in os.environ.items() if not k.startswith("ILS_") and k!="LOCALSERVICE_TOKEN_FILE"}
env.update({"ILS_PROJECT_ID":"ioant-clip","ILS_PLATFORM":platform,"ILS_ARCHITECTURE":"arm64","ILS_LANE":lane,"ILS_ENVIRONMENT":"Production","ILS_PUBLISH_MODE":"artifact-only","ILS_OUTPUT_DIR":str(out),"ILS_GIT_COMMIT":head,"ILS_APPLE_TEAM_ID":team,"ILS_APPLE_SIGNING_IDENTITY":plan["identity"],"PYTHONDONTWRITEBYTECODE":"1","CLIP_PRIVATE_COMMERCE_VALIDATION":"1"})
# ASC identity and product creation verified in ils_clip_pro_draft_run_20261206;
# product is MISSING_METADATA, not activated. Real Sandbox test remains a separate gate.
print("COMMERCE_VALIDATION_OUTPUT",out,flush=True)
print("COMMERCE_VALIDATION_COMMIT",head,flush=True)
subprocess.run(["/bin/bash","scripts/ils-build-store-candidate.sh",lane,"--commerce-validation"],env=env,check=True)
result=json.loads((out/"commerce-validation-result.json").read_text())
assert result["commerce_validation"] and result["publication_allowed"] is False
assert result["store_product_id"]=="com.ioant.clip.pro.lifetime" and result["lane"]==lane and result["version"]=="1.0.0"
assert not (out/"ils-result.json").exists()
print("COMMERCE_VALIDATION_ARTIFACT_VERIFIED",json.dumps(result),flush=True)
