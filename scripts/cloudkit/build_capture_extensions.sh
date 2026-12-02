#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
export USER="$(id -un)" LOGNAME="$(id -un)"
root="$PWD"
python3 scripts/prepare_capture_extensions.py
# XcodeGen resolves relative paths from the spec; --project controls output.
# Generate a root-level spec through a temporary, ignored file.
if [ -e "$root/.clip-extension-build.yml" ]; then
  echo "NOTE: previous fixed-name generated spec exists; preserving it without reuse."
fi
# Each execution owns its own spec; an interrupted task cannot block the next one.
spec="$(mktemp "$root/.clip-extension-build.XXXXXXXX")"
trap 'rm -f "$spec" "$spec.yml"' EXIT
mv "$spec" "$spec.yml"
cp GeneratedExtensions/project.yml "$spec.yml"
xcodegen generate --spec "$spec.yml"
rm -f "$spec.yml"
cache=/Volumes/LunaDrive/DeveloperCache
if [ -d "$cache" ] && [ -w "$cache" ]; then derived="$cache/projects/ioant-clip/DerivedData/CloudKitCaptureExtensions"; else derived="$root/DerivedData/CloudKitCaptureExtensions"; fi
mkdir -p "$derived"
platform="$1"
lane="$platform"
scheme="ioant-Clip-$platform"
case "$platform" in
  macOS) dest="platform=macOS"; product="Debug/ioant-Clip-macOS.app";;
  iOS) dest="generic/platform=iOS"; product="Debug-iphoneos/ioant-Clip-iOS.app";;
  simulator) lane=SimulatorResponsiveLibrary; scheme=ioant-Clip-iOS; dest="generic/platform=iOS Simulator"; product="Debug-iphonesimulator/ioant-Clip-iOS.app";;
  *) exit 2;;
esac
if [ "$platform" = simulator ]; then
  signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES)
else
  python3 scripts/cloudkit/check_development_identity.py --team 64RS366WKG | grep '^PASS: Apple Development private-key signing'
  signing=(-allowProvisioningUpdates CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES)
fi
# Daily builds are explicitly internal. Public releases never match these channels.
case "$platform" in
  macOS) update_channel=macos-test;;
  iOS) update_channel=ios-adhoc;;
  simulator) update_channel=ios-simulator;;
esac
update_endpoint="https://clip.ioant.com/updates.json"
build_number="$(git rev-list --count HEAD)"
[[ "$build_number" =~ ^[1-9][0-9]*$ ]]
log="$derived/$lane.log"
echo "BUILD_START platform=$platform scheme=$scheme"
if ! xcodebuild -project ioant-Clip.xcodeproj -scheme "$scheme" -configuration Debug -destination "$dest" -derivedDataPath "$derived/$lane" "${signing[@]}" "CLIP_UPDATE_CHANNEL=$update_channel" "CLIP_UPDATE_FEED_URL=$update_endpoint" "CURRENT_PROJECT_VERSION=$build_number" build >"$log" 2>&1; then
  echo "BUILD_FAILED platform=$platform"
  grep -E 'error:|warning:|BUILD FAILED' "$log" | tail -n 35 || true
  exit 1
fi
app="$derived/$lane/Build/Products/$product"
if [ "$platform" = simulator ]; then
  PYTHONDONTWRITEBYTECODE=1 python3 scripts/cloudkit/verify_simulator_smoke.py "$app" com.ioant.clip.ios development
else
  PYTHONDONTWRITEBYTECODE=1 python3 scripts/cloudkit/verify_signed_review.py "$platform" "$app" 64RS366WKG iCloud.com.ioant.clip
fi
PYTHONDONTWRITEBYTECODE=1 python3 scripts/cloudkit/verify_capture_extensions.py "$platform" "$app"
python3 scripts/test_app_icons.py "$app"
python3 - "$app" "$platform" "$update_channel" "$update_endpoint" "$build_number" <<'PY'
import pathlib, plistlib, sys
app, platform, channel, endpoint, build = sys.argv[1:]
base = pathlib.Path(app) / "Contents" if platform == "macOS" else pathlib.Path(app)
info = plistlib.loads((base / "Info.plist").read_bytes())
assert info["ClipUpdateChannel"] == channel
assert info["ClipUpdateFeedURL"] == endpoint
assert str(info["CFBundleVersion"]) == build
for extension in (base / "PlugIns").glob("*.appex"):
    extbase = extension / "Contents" if platform == "macOS" else extension
    ext = plistlib.loads((extbase / "Info.plist").read_bytes())
    assert str(ext["CFBundleVersion"]) == build
    assert ext["CFBundleShortVersionString"] == info["CFBundleShortVersionString"]
print("UPDATE_BUNDLE_PASS", channel, info["CFBundleShortVersionString"], build, endpoint)
PY
