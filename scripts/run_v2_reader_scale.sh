#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLIP_READER_SCALE=1
bash scripts/test_webkit_render.sh
