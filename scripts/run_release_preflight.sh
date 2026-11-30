#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
export USER="$(id -un)" LOGNAME="$(id -un)"
root="$PWD"
python3 scripts/prepare_capture_extensions.py
spec="$root/.clip-extension-build.yml"
test ! -e "$spec"
trap 'rm -f "$spec"' EXIT
cp GeneratedExtensions/project.yml "$spec"
# Same extension-enabled source layout, explicitly unsigned and no portal access.
xcodegen generate --spec "$spec"
cache=/Volumes/LunaDrive/DeveloperCache
if [ -d "$cache" ] && [ -w "$cache" ]; then
  derived="$cache/projects/ioant-clip/DerivedData/ReleasePreflight"
else
  derived="$root/DerivedData/ReleasePreflight"
fi
mkdir -p "$derived"
for platform in macOS iOS; do
  case "$platform" in
    macOS) dest="platform=macOS"; product="Release/ioant-Clip-macOS.app";;
    iOS) dest="generic/platform=iOS"; product="Release-iphoneos/ioant-Clip-iOS.app";;
  esac
  log="$derived/$platform.log"
  echo "BEGIN unsigned Release-mode preflight $platform"
  if ! xcodebuild -project ioant-Clip.xcodeproj -scheme "ioant-Clip-$platform" -configuration Release \
      -destination "$dest" -derivedDataPath "$derived/$platform" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build >"$log" 2>&1; then
    grep -E 'error:|warning:|BUILD FAILED' "$log" | tail -n 40 || true
    exit 1
  fi
  app="$derived/$platform/Build/Products/$product"
  python3 scripts/release_preflight.py "$platform" "$app"
  python3 scripts/test_app_icons.py "$app"
  python3 scripts/test_localization.py "$app"
done
echo "PASS: unsigned compilation and package structure only; no signed archive or production deployment"
