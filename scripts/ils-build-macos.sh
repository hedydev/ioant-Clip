#!/usr/bin/env bash
set -Eeuo pipefail
[[ ${1:---test} == "--test" && $# -le 1 ]] || { echo 'Use --test only; public release is not approved for Clip' >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec bash "$ROOT/scripts/ils-build-apple.sh" macos-test
