#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
/usr/bin/swiftc -swift-version 5 App/Features/Reader/LocalMediaEngine.swift scripts/test_media_engine_client.swift -o "$tmp/media-engine-client"
"$tmp/media-engine-client"
