#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/prepare_capture_extensions.py
python3 scripts/test_extension_icons.py --generated
node --check BrowserExtension/Popup/popup.js
git diff --check
