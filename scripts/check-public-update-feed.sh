#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/validate-update-feed.py --public
