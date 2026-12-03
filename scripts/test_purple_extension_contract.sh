#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_mac_share_contract.py
python3 scripts/test_extension_status_ui.py
python3 scripts/test_share_brand_contract.py
bash scripts/test_theme_preferences.sh
bash scripts/test_guide_presentation.sh
