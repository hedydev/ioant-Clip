#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
node --check BrowserExtension/Popup/popup.js
node scripts/test_popup_capture.js
node scripts/test_safari_popup_connection.js
node scripts/test_popup_language.js
node scripts/test_connection_worker.js
python3 scripts/test_extension_localization.py
python3 scripts/test_popup_layout.py
bash scripts/test_extension_icons.sh
git diff --check
