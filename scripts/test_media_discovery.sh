#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/build_capture_bundle.py --check
node --check BrowserExtension/CaptureEngine/injected.js
swift test --filter NoteMediaTests
