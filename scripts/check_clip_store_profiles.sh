#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/store_signing_preflight.py --inventory-team 64RS366WKG
