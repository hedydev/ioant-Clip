#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
/usr/bin/python3 scripts/profile_tiktok_clip.py
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
/usr/bin/swiftc -swift-version 5 $(find Sources/ClipCore -name "*.swift" -type f | sort) App/Platform/WebKit/PreviewWebView.swift scripts/profile_tiktok_clip.swift -o "$tmp/profile"
"$tmp/profile"
