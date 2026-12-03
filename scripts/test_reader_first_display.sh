#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --filter 'ClipAsset|ClipHTMLSegments|ClipReaderCancellation'
python3 scripts/test_reader_first_display.py
