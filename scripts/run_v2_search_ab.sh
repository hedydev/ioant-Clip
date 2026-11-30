#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLIP_RUN_SEARCH_AB=1
bash scripts/run_v2_local_scale.sh
