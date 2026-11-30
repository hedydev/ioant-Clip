#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
PYTHONDONTWRITEBYTECODE=1 /usr/bin/python3 scripts/test_verify_v2_library.py
# No IDs or legacy hashes are printed to the execution log.
PYTHONDONTWRITEBYTECODE=1 /usr/bin/python3 scripts/verify_v2_library.py | /usr/bin/python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["v2Ready"], "V2 schema incomplete"; print("PASS: V2 schema and foreign keys; clips:",len(d["v2IDs"])); print("Legacy fingerprint files present:",len(d["legacy"]))'
bash scripts/cloudkit/inspect_clip_mac_processes.sh
