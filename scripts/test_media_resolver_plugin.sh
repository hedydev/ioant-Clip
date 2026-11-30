#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
python3 -m unittest discover -s Plugins/MediaResolver -p test_resolver.py
printf '%s' '{"version":1,"action":"capabilities"}' | python3 Plugins/MediaResolver/resolver.py
