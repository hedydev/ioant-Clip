#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache=/Volumes/LunaDrive/DeveloperCache
if [ -d "$cache" ] && [ -w "$cache" ]; then derived="$cache/projects/ioant-clip/DerivedData/CloudKitCaptureExtensions"; else derived="$PWD/DerivedData/CloudKitCaptureExtensions"; fi
python3 scripts/test_localization.py "$derived/macOS/Build/Products/Debug/ioant-Clip-macOS.app" "$derived/SimulatorResponsiveLibrary/Build/Products/Debug-iphonesimulator/ioant-Clip-iOS.app"
