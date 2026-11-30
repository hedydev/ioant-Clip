#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
node --check BrowserExtension/Popup/popup.js
node scripts/test_popup_capture.js
node scripts/test_popup_language.js
python3 scripts/test_extension_localization.py
bash scripts/test_extension_icons.sh
git diff --check
