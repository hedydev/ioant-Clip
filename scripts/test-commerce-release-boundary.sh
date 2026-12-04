#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
# Separate scratch paths keep both compile environments independent and do not
# disturb the daily app or database. Tests create temporary fixture libraries.
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/clip-commerce-compile.XXXXXXXX")"
trap 'rm -rf -- "$ROOT"' EXIT
swift test --scratch-path "$ROOT/development" --filter ClipCommerceTests
swift test --scratch-path "$ROOT/production" -Xswiftc -DCLIP_CLOUDKIT_PRODUCTION --filter ClipCommerceTests
python3 scripts/test_production_configuration.py
