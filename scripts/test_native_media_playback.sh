#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library App/Features/Reader/MediaEngineTypes.swift App/Features/Reader/MediaServerClient.swift scripts/probe_media_playback.swift -o "$work/probe"
python3 scripts/test_native_media_playback.py "$work/probe"
