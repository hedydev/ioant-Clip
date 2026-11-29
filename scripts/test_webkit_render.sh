#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
/usr/bin/swiftc -swift-version 5 $(find Sources/ClipCore -name "*.swift" -type f | sort) App/Platform/WebKit/PreviewWebView.swift App/Features/Reader/ClipPDFRenderer.swift App/Features/Reader/ClipImageRenderer.swift App/Features/Reader/ClipHTMLRenderer.swift App/Features/Reader/MediaThumbnail.swift scripts/webkit_render_test.swift -o "$tmp/render-test"
"$tmp/render-test"
