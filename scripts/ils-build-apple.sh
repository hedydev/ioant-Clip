#!/usr/bin/env bash
# ioant-Clip ILS build: extension-enabled, package-only, no install/launch/upload.
set -Eeuo pipefail
MODE="${1:-}"
case "$MODE" in macos-test|ios-simulator|ios-adhoc) ;; *) echo 'Expected macos-test, ios-simulator or ios-adhoc' >&2; exit 2;; esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
OUT="${ILS_OUTPUT_DIR:?ILS_OUTPUT_DIR required; run from the ILS Build Profile}"
[[ "$OUT" == /* ]] || { echo 'ILS_OUTPUT_DIR must be absolute' >&2; exit 2; }
TEAM="${ILS_APPLE_TEAM_ID:-}"
IDENTITY="${ILS_APPLE_SIGNING_IDENTITY:-}"
TARGET="${ILS_GIT_COMMIT:-}"
STAGE=""
DRAFT=""
SPEC=""
CURRENT_STAGE=preflight

fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
event() { printf 'ILS_EVENT %s\n' "$1"; }
on_exit() {
  local rc=$?
  trap - EXIT
  if ((rc != 0)); then
    printf 'ILS_EVENT {"stage":"%s","state":"failed","message":"ioant-Clip ILS package failed; see build log"}\n' "$CURRENT_STAGE"
    [[ -z "$DRAFT" ]] || /bin/rm -f -- "$DRAFT"
  fi
  [[ -z "$STAGE" ]] || /bin/rm -rf -- "$STAGE"
  [[ -z "$SPEC" ]] || /bin/rm -f -- "$SPEC"
  exit "$rc"
}
trap on_exit EXIT

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail 'ILS Clip Apple build requires Apple Silicon Mac'
for tool in git python3 xcodegen xcodebuild xcrun /usr/bin/codesign /usr/bin/ditto /usr/bin/hdiutil /usr/bin/lipo /usr/bin/shasum /usr/bin/security; do
  command -v "$tool" >/dev/null 2>&1 || fail "Missing required tool: $tool"
done
HEAD="$(git rev-parse HEAD)"
[[ -z "$TARGET" || "$HEAD" == "$TARGET" ]] || fail 'Local HEAD differs from ILS source snapshot'
[[ -z "${ILS_LANE:-}" || "$MODE" == "$ILS_LANE" ]] || fail 'ILS lane mismatch'
[[ -z "${ILS_PROJECT_ID:-}" || "${ILS_PROJECT_ID}" == ioant-clip ]] || fail 'ILS project ID mismatch'
VERSION="$(python3 - <<'PY'
import pathlib, re
source = pathlib.Path("project.yml").read_text()
values = re.findall(r"^\s*MARKETING_VERSION:\s*['\"]?([0-9]+\.[0-9]+\.[0-9]+)", source, re.M)
assert len(values) == 1, "expected one MARKETING_VERSION in project.yml"
print(values[0])
PY
)"
BUILD="${ILS_BUILD_NUMBER:-$(git rev-list --count HEAD)}"
[[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || fail 'Build number must be a positive integer'
[[ -z "${ILS_VERSION:-}" || "${ILS_VERSION}" == "$VERSION" ]] || fail 'ILS_VERSION must match project.yml'

if [[ "$MODE" == macos-test ]]; then
  [[ "$IDENTITY" == Apple\ Development:* ]] || fail 'macos-test requires ILS-selected Apple Development identity'
  [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || fail 'macos-test requires the actual Apple Team ID'
  IDENTITIES="$(/usr/bin/security find-identity -v -p codesigning)"
  /usr/bin/grep -Fq "\"$IDENTITY\"" <<<"$IDENTITIES" || fail 'Apple Development signing identity not present in Keychain'
elif [[ "$MODE" == ios-adhoc ]]; then
  [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || fail 'ios-adhoc requires ILS-selected Apple Team'
fi

/bin/mkdir -p "$OUT"
RESULT="$OUT/ils-result.json"
[[ ! -e "$RESULT" ]] || fail 'ILS output already has a completed result; use a new Build Job'
SHORT="${HEAD:0:12}"
CACHE="/Volumes/LunaDrive/DeveloperCache/projects/ioant-clip/DerivedData"
if [[ ! -d /Volumes/LunaDrive/DeveloperCache || ! -w /Volumes/LunaDrive/DeveloperCache ]]; then
  CACHE="$ROOT/DerivedData/ILS"
fi
DERIVED="$CACHE/$MODE/$SHORT"
LOG="$OUT/xcodebuild.log"
/bin/mkdir -p "$DERIVED"

CURRENT_STAGE=preflight
event '{"stage":"preflight","state":"started","message":"Preparing Clip extension-enabled project without modifying app data"}'
# The plain root project.yml does not embed Safari/Share extensions. Use the
# existing project generator for the real app + capture extensions instead.
# GeneratedExtensions/ and the temporary root spec are git-ignored.
# ILS runs non-interactively: XcodeGen requires USER even when the service
# environment omitted it. Resolve the actual process user, not a hardcoded name.
export USER="$(/usr/bin/id -un)"
export LOGNAME="$USER"
[[ -n "$USER" ]] || fail 'Unable to resolve current build username'
python3 scripts/prepare_capture_extensions.py
# Each ILS run owns only its unique root-level spec. Preserve the old
# fixed-name spec (including any developer-owned file) without reusing it.
SPEC="$(/usr/bin/mktemp "$ROOT/.clip-extension-build.XXXXXXXX")"
/bin/mv -- "$SPEC" "$SPEC.yml"
SPEC="$SPEC.yml"
/bin/cp "$ROOT/GeneratedExtensions/project.yml" "$SPEC"
xcodegen generate --spec "$SPEC"
[[ -d ioant-Clip.xcodeproj ]] || fail 'XcodeGen did not create extension-enabled Xcode project'
event '{"stage":"preflight","state":"succeeded","message":"Extension-enabled Clip Xcode project generated"}'

XCODE_ARGS=( -project ioant-Clip.xcodeproj )
XCODE_ARGS+=( -configuration Release )
XCODE_ARGS+=( -derivedDataPath "$DERIVED" )
XCODE_ARGS+=( "MARKETING_VERSION=$VERSION" "CURRENT_PROJECT_VERSION=$BUILD" )
XCODE_ARGS+=( "CLIP_CLOUDKIT_CONTAINER=iCloud.com.ioant.clip" )
# Internal builds never consume a public release channel.
XCODE_ARGS+=( "CLIP_UPDATE_CHANNEL=$MODE" "CLIP_UPDATE_FEED_URL=${CLIP_ILS_UPDATE_FEED_URL:-}" )
run_build() {
  if ! xcodebuild "$@" >"$LOG" 2>&1; then
    /usr/bin/grep -E 'error:|fatal error:|BUILD FAILED|Signing for|provisioning profile|certificate' "$LOG" | /usr/bin/tail -n 45 >&2 || true
    /usr/bin/tail -n 40 "$LOG" >&2 || true
    fail "Xcode failed; full log at $LOG"
  fi
}
verify() {
  python3 scripts/ils-verify-package.py "$@"
  python3 scripts/test_app_icons.py "$2"
  python3 scripts/test_localization.py "$2"
}
write_result() {
  local artifact="$1" distribution="$2" bundle="$3" platform="$4"
  [[ -s "$artifact" ]] || fail 'Final artifact is absent or empty'
  local sha
  sha="$(/usr/bin/shasum -a 256 "$artifact" | /usr/bin/awk '{print $1}')"
  python3 - "$RESULT" "$MODE" "$artifact" "$VERSION" "$BUILD" "$bundle" "$platform" "$distribution" "$sha" <<'PY'
import json, os, sys
path, lane, artifact, version, build, bundle, platform, distribution, sha = sys.argv[1:]
payload={"schema_version":1,"status":"succeeded","lane":lane,"platform":platform,
         "artifact":artifact,"version":version,"build":build,"architecture":"arm64",
         "bundle_id":bundle,"distribution":distribution,"sha256":sha}
temp=path+".tmp"
with open(temp,"w") as stream:
    json.dump(payload,stream,indent=2)
    stream.write("\n")
os.replace(temp,path)
PY
  printf 'CLIP_ILS_PACKAGE_PASS lane=%s artifact=%s sha256=%s\n' "$MODE" "$artifact" "$sha"
}

case "$MODE" in
macos-test)
  CURRENT_STAGE=build
  event '{"stage":"build","state":"started","message":"Building Clip macOS Release app with Apple Development signing"}'
  # Automatic provisioning requires the generic signing class. The ILS-selected
  # exact leaf certificate is still verified on the finished app and used for DMG signing.
  # generic/platform=macOS can build a universal Release binary. The ILS
  # macos-test Profile is arm64, including its embedded Safari extension.
  [[ "${ILS_ARCHITECTURE:-arm64}" == arm64 ]] || fail 'Clip macos-test requires an arm64 Profile'
  run_build "${XCODE_ARGS[@]}" -scheme ioant-Clip-macOS -destination 'generic/platform=macOS' \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    -allowProvisioningUpdates "DEVELOPMENT_TEAM=$TEAM" CODE_SIGN_STYLE=Automatic \
    "CODE_SIGN_IDENTITY=Apple Development" CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES build
  APP="$DERIVED/Build/Products/Release/ioant-Clip-macOS.app"
  CURRENT_STAGE=validate
  event '{"stage":"validate","state":"started","message":"Validating Clip app, Safari extension, App Group and signing"}'
  verify macos-test "$APP" "$TEAM" "$VERSION" "$BUILD" "$IDENTITY"
  STAGE="$(/usr/bin/mktemp -d "$OUT/.clip-ils-stage.XXXXXXXX")"
  /usr/bin/ditto "$APP" "$STAGE/ioant-Clip-macOS.app"
  /bin/ln -s /Applications "$STAGE/Applications"
  verify macos-test "$STAGE/ioant-Clip-macOS.app" "$TEAM" "$VERSION" "$BUILD" "$IDENTITY"
  CURRENT_STAGE=package
  event '{"stage":"package","state":"started","message":"Bundling directly loadable Chrome/Edge extension and double-click bridge installer"}'
  # Keep Safari as a signed .appex inside Clip.app; Chrome/Edge remains a
  # separate unpacked MV3 ZIP and OPTIONAL user-run native host installer.
  # Nothing registers browser hosts or modifies installed browser profiles.
  python3 scripts/ils-package-chromium.py --destination "$STAGE"
  CHROMIUM_ZIP="$STAGE/Chrome/ioant-Clip-Chromium-Extension.zip"
  [[ -s "$CHROMIUM_ZIP" ]] || fail 'Chromium extension ZIP is missing'
  CHROMIUM_COMPANION="$OUT/ioant-Clip-$VERSION-$BUILD-Chromium-Extension.zip"
  [[ ! -e "$CHROMIUM_COMPANION" ]] || fail 'Chromium companion output already exists'
  /bin/mv "$CHROMIUM_ZIP" "$CHROMIUM_COMPANION"
  [[ -f "$STAGE/Chrome/ioant-Clip-Chromium-Extension/manifest.json" ]] || fail "Unpacked extension missing"
  [[ -x "$STAGE/Chrome/Install Browser Bridge.command" ]] || fail "Bridge launcher missing or not executable"
  event '{"stage":"package","state":"started","message":"Creating Clip DMG with Safari and Chrome extension companion; no Finder or mounting"}'
  DRAFT="$OUT/.ioant-Clip-building.dmg"
  [[ ! -e "$DRAFT" ]] || fail 'DMG draft already exists'
  FINAL="$OUT/ioant-Clip-$VERSION-$BUILD-macOS-arm64-test.dmg"
  /usr/bin/hdiutil create -volname ioant-Clip -srcfolder "$STAGE" -format UDZO "$DRAFT"
  /usr/bin/hdiutil verify "$DRAFT"
  /usr/bin/codesign --force --sign "$IDENTITY" "$DRAFT"
  /usr/bin/codesign --verify --verbose=2 "$DRAFT"
  /bin/mv -- "$DRAFT" "$FINAL"
  DRAFT=""
  write_result "$FINAL" apple-development com.ioant.clip.macos macos
  ;;
ios-simulator)
  CURRENT_STAGE=build
  event '{"stage":"build","state":"started","message":"Building iOS Simulator app with embedded Safari and Share extensions"}'
  run_build "${XCODE_ARGS[@]}" -scheme ioant-Clip-iOS \
    -destination 'generic/platform=iOS Simulator' CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES build
  APP="$DERIVED/Build/Products/Release-iphonesimulator/ioant-Clip-iOS.app"
  CURRENT_STAGE=validate
  event '{"stage":"validate","state":"started","message":"Checking simulator architecture, extensions and embedded assets"}'
  verify ios-simulator "$APP" "" "$VERSION" "$BUILD" ""
  CURRENT_STAGE=package
  event '{"stage":"package","state":"started","message":"Packaging simulator .app as ZIP (no device installation)"}'
  FINAL="$OUT/ioant-Clip-$VERSION-$BUILD-ios-simulator-arm64.zip"
  [[ ! -e "$FINAL" ]] || fail 'Simulator ZIP already exists'
  /usr/bin/ditto -c -k --keepParent "$APP" "$FINAL"
  /usr/bin/unzip -tq "$FINAL" >/dev/null
  write_result "$FINAL" simulator com.ioant.clip.ios ios
  ;;
ios-adhoc)
  # This is registered-device distribution, NOT App Store/TestFlight or
  # promotion of the Development CloudKit schema to Production.
  ARCHIVE="$OUT/ioant-Clip-$VERSION-$BUILD.xcarchive"
  EXPORT="$OUT/adhoc-export"
  OPTIONS="$OUT/ExportOptions.plist"
  [[ ! -e "$ARCHIVE" && ! -e "$EXPORT" && ! -e "$OPTIONS" ]] ||
    fail 'Ad Hoc build output already exists; use a fresh Build Job'
  CURRENT_STAGE=archive
  event '{"stage":"archive","state":"started","message":"Archiving registered iPhoneOS Clip with Safari and Share extensions"}'
  run_build "${XCODE_ARGS[@]}" -scheme ioant-Clip-iOS -sdk iphoneos \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates "DEVELOPMENT_TEAM=$TEAM" \
    CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES \
    SDKROOT=iphoneos SUPPORTED_PLATFORMS=iphoneos archive
  APP="$ARCHIVE/Products/Applications/ioant-Clip-iOS.app"
  CURRENT_STAGE=validate
  event '{"stage":"validate","state":"started","message":"Validating signed iPhoneOS archive and extension identities"}'
  verify ios-archive "$APP" "$TEAM" "$VERSION" "$BUILD" ""
  cat > "$OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>release-testing</string>
<key>iCloudContainerEnvironment</key><string>Development</string>
<key>destination</key><string>export</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$TEAM</string>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>stripSwiftSymbols</key><true/>
</dict></plist>
EOF
  CURRENT_STAGE=export
  event '{"stage":"export","state":"started","message":"Exporting release-testing IPA for registered devices"}'
  if ! xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
    -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates >"$OUT/xcode-export.log" 2>&1; then
    /usr/bin/tail -n 50 "$OUT/xcode-export.log" >&2 || true
    fail 'Ad Hoc IPA export failed; see xcode-export.log'
  fi
  shopt -s nullglob
  IPAS=("$EXPORT"/*.ipa)
  (( ${#IPAS[@]} == 1 )) || fail 'Expected exactly one IPA'
  FINAL="$OUT/ioant-Clip-$VERSION-$BUILD-adhoc.ipa"
  /bin/cp "${IPAS[0]}" "$FINAL"
  CURRENT_STAGE=validate
  event '{"stage":"validate","state":"started","message":"Validating exported Ad Hoc IPA, provisioning and extension signatures"}'
  STAGE="$(/usr/bin/mktemp -d "$OUT/.clip-ils-ipa.XXXXXXXX")"
  /usr/bin/unzip -q "$FINAL" -d "$STAGE"
  verify ios-adhoc "$STAGE/Payload/ioant-Clip-iOS.app" "$TEAM" "$VERSION" "$BUILD" ""
  write_result "$FINAL" release-testing com.ioant.clip.ios ios
  ;;
esac
CURRENT_STAGE=complete
event '{"stage":"complete","state":"succeeded","message":"ioant-Clip ILS build artifact is ready; not installed or uploaded"}'
