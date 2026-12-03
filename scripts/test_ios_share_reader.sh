#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_localization.py
python3 scripts/test_share_brand_contract.py
swift test --filter ExtensionCaptureTests
bash scripts/test_webkit_page_capture.sh
