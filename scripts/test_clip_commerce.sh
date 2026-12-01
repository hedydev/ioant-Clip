#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_localization.py
swift test --filter 'ClipCommerceTests|CloudAccountHistoryTests'
