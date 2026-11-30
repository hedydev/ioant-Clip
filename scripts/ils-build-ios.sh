#!/usr/bin/env bash
set -Eeuo pipefail
[[ ${1:-} == "--adhoc" && $# -eq 1 ]] || { echo 'Only --adhoc is enabled; TestFlight requires release readiness and explicit approval' >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec bash "$ROOT/scripts/ils-build-apple.sh" ios-adhoc
