#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export PYTHONDONTWRITEBYTECODE=1
python3 scripts/test_production_configuration.py
python3 scripts/test_ils_integration.py
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
for mode in DEVELOPMENT PRODUCTION; do
  /usr/bin/swiftc -swift-version 5 -D CLIP_CLOUDKIT_REVIEW -D "CLIP_CLOUDKIT_$mode" \
    App/Features/Library/LibraryLocation.swift App/Features/Sync/Providers/CloudKitReviewConfiguration.swift \
    scripts/test_production_runtime.swift -o "$tmp/$mode"
  "$tmp/$mode"
done
echo CLIP_PRODUCTION_CONFIGURATION_VALIDATED
