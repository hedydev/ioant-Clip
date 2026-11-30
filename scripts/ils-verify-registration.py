#!/usr/bin/env python3
"""Read-only assertion that running ILS has the correct Clip source and lanes."""
import importlib.util
import json
import os
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
ILS=Path(os.environ.get("ILS_LOCAL_CHECKOUT",str(Path.home()/"Documents/workspace/ioant-localservice")))
URL=os.environ.get("ILS_LOCAL_URL","http://127.0.0.1:8787")
assert URL in ("http://127.0.0.1:8787","http://localhost:8787"), "Unexpected ILS origin"
manifest=json.loads((ROOT/".ils/project.json").read_text())
modpath=ILS/"scripts/import-ils-project.py"
assert modpath.is_file(), "ILS importer not found"
spec=importlib.util.spec_from_file_location("clip_ils_readback",modpath)
mod=importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
token=(ILS/".localservice/admin-token").read_text().strip()
assert len(token)>=32, "ILS token not configured"
projects=mod.api(URL,token,"GET","/api/projects")
project=next((p for p in projects if p.get("id")=="ioant-clip"),None)
assert project and project.get("name")=="ioant-Clip", "Clip ILS project missing"
source=mod.api(URL,token,"GET","/api/projects/ioant-clip/build-source")
assert source.get("path")==str(ROOT), "ILS Clip source checkout path mismatch"
assert source.get("branch")=="main", "ILS Clip source branch mismatch"
profiles=mod.api(URL,token,"GET","/api/projects/ioant-clip/release-profiles")
expected={p["id"]:p for p in manifest["profiles"]}
found={p["id"]:p for p in profiles}
assert set(expected).issubset(found), "ILS missing Clip release profiles"
for ident,profile in expected.items():
    active=found[ident]
    for key in ("lane","platform","architecture","result_contract","build_command"):
        assert active.get(key)==profile.get(key),(ident,key,"ILS profile differs from Clip source")
    if ident=="ios-adhoc":
        assert active.get("apple_team_id"), "iOS Ad Hoc Profile has no Apple Team"
print("CLIP_ILS_READBACK_PASS project=ioant-clip source=main profiles="+",".join(sorted(expected)))
print("No build, install, token rotation or publication was requested")
