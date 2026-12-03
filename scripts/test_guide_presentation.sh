#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/generate_native_guide.py
python3 scripts/test_usage_guide.py
python3 scripts/test_sheet_theme_contract.py
python3 scripts/test_library_ui_contract.py
python3 scripts/test_localization.py
