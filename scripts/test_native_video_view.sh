#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_basic_media_contract.py
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
/usr/bin/swiftc -swift-version 5 $(find Sources/ClipCore -name '*.swift' -type f | sort) App/DesignSystem/LayoutMetrics.swift App/Features/Reader/NativeMediaPlayer.swift scripts/native_video_view_smoke.swift -o "$tmp/native-video-smoke"
"$tmp/native-video-smoke"
