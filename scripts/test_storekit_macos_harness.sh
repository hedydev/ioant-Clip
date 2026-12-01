#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/test_storekit_harness.sh macOS
