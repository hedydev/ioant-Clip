#!/usr/bin/env bash
set -Eeuo pipefail
[[ $# -eq 0 ]] || { echo 'Simulator build has no arguments' >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec bash "$ROOT/scripts/ils-build-apple.sh" ios-simulator
