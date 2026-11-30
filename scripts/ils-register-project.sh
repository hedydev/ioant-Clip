#!/usr/bin/env bash
# One-time/idem ILS administration, NOT an app build step. Imports Clip only.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ILS_ROOT="${ILS_LOCAL_CHECKOUT:-$HOME/Documents/workspace/ioant-localservice}"
ILS_URL="${ILS_LOCAL_URL:-http://127.0.0.1:8787}"
[[ "$ILS_URL" == "http://127.0.0.1:8787" || "$ILS_URL" == http://localhost:8787 ]] ||
  { echo 'ERROR: refusing non-local or unexpected ILS administration target' >&2; exit 2; }
[[ -f "$ILS_ROOT/scripts/import-ils-project.py" && -s "$ILS_ROOT/.localservice/admin-token" ]] ||
  { echo 'ERROR: existing ILS importer or local administrator token unavailable' >&2; exit 2; }
[[ -f "$ROOT/.ils/project.json" ]] || { echo 'ERROR: Clip ILS manifest absent' >&2; exit 2; }
TEAM="${ILS_CLIP_APPLE_TEAM_ID:-$(python3 - "$ROOT/scripts/prepare_capture_extensions.py" <<'PY'
from pathlib import Path
import re,sys
source=Path(sys.argv[1]).read_text()
matches=re.findall(r'"DEVELOPMENT_TEAM":"([A-Z0-9]{10})"',source)
if len(matches)!=1: raise SystemExit("Clip XcodeGen signing Team configuration not uniquely identifiable")
print(matches[0])
PY
)}"
[[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo 'ERROR: invalid selected Apple Team ID' >&2; exit 2; }
# Confirm no namespace collision before the official idempotent import.
PYTHONDONTWRITEBYTECODE=1 python3 - "$ILS_ROOT" "$ILS_URL" <<'PY'
import importlib.util
import pathlib
import sys
root,url=sys.argv[1:]
src=pathlib.Path(root)/"scripts/import-ils-project.py"
spec=importlib.util.spec_from_file_location("clip_ils_admin",src)
mod=importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
token=(pathlib.Path(root)/".localservice/admin-token").read_text().strip()
projects=mod.api(url,token,"GET","/api/projects")
assert isinstance(projects,list), "ILS GET /api/projects returned unexpected data"
for item in projects:
    if item.get("id")=="ioant-clip":
        assert item.get("name") in ("ioant-Clip","ioant-clip"), "ILS project ID collision"
        print("ILS Clip project exists; updating only this project's build source and profiles")
        break
else:
    print("ILS Clip project absent; creating this project")
PY
python3 "$ILS_ROOT/scripts/import-ils-project.py" --project-dir "$ROOT" \
  --apple-team "$TEAM" --ils-url "$ILS_URL" --dry-run
# User authorized registering Clip in the running ILS. No source checkout,
# other project, credentials or public release is modified by this importer.
python3 "$ILS_ROOT/scripts/import-ils-project.py" --project-dir "$ROOT" \
  --apple-team "$TEAM" --ils-url "$ILS_URL"
echo 'CLIP_ILS_REGISTRATION_COMPLETE (profiles and build-source only; no package built)'
