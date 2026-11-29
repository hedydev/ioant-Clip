#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
/usr/bin/python3 scripts/profile_youtube_cursor.py
bash scripts/test_webkit_render.sh
