#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --filter ClipCommerceTests
python3 scripts/test_localization.py
python3 scripts/test_purchase_paywall.py
python3 scripts/test_tag_recommendations.py
python3 scripts/test_reader_cloud_actions.py
python3 scripts/test_library_ui_contract.py
