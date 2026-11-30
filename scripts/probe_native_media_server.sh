#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library App/Features/Reader/MediaEngineTypes.swift App/Features/Reader/MediaServerClient.swift scripts/probe_native_media_server.swift -o "$work/probe"
"$work/probe"
