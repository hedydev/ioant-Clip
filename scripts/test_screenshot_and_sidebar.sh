#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --filter ScreenScreenshotTests
python3 scripts/test_screenshot_confirmation.py
python3 scripts/test_library_ui_contract.py
python3 scripts/test_localization.py
python3 scripts/test_purchase_paywall.py
