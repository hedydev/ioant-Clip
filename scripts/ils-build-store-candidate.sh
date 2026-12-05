#!/bin/bash
# Production export ONLY. No provisioning updates, upload, install or release publication.
set -Eeuo pipefail
export PYTHONDONTWRITEBYTECODE=1
MODE="${1:-}"
COMMERCE="${2:-}"
[[ $# -le 2 && ( -z "$COMMERCE" || "$COMMERCE" == --commerce-validation ) ]] || exit 2
if [[ -n "$COMMERCE" ]]; then
  [[ "${CLIP_PRIVATE_COMMERCE_VALIDATION:-}" == 1 ]] || { echo "Explicit private commerce validation authorization required" >&2; exit 2; }
fi
VERIFY_ARGS=()
RESULT_NAME=ils-result.json
if [[ -n "$COMMERCE" ]]; then VERIFY_ARGS=(--commerce-validation); RESULT_NAME=commerce-validation-result.json; fi
case "$MODE" in
  macos-appstore) PLATFORM=macos; SCHEME=ioant-Clip-macOS; DEST='generic/platform=macOS';;
  ios-appstore) PLATFORM=ios; SCHEME=ioant-Clip-iOS; DEST='generic/platform=iOS';;
  *) echo 'Expected macos-appstore or ios-appstore' >&2; exit 2;;
esac
fail() { echo "ERROR: $*" >&2; exit 1; }
event() { printf 'ILS_EVENT %s\n' "$1"; }
[[ "${ILS_PUBLISH_MODE:-}" == artifact-only && "${ILS_ENVIRONMENT:-}" == Production && "${ILS_LANE:-}" == "$MODE" ]] || fail 'Explicit Production artifact-only ILS lane required'
[[ "${ILS_PLATFORM:-}" == "$PLATFORM" && "${ILS_ARCHITECTURE:-}" == arm64 && "${ILS_PROJECT_ID:-}" == ioant-clip ]] || fail 'Unexpected ILS platform, architecture or project'
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="${ILS_OUTPUT_DIR:?}"
TEAM="${ILS_APPLE_TEAM_ID:?}"
IDENTITY="${ILS_APPLE_SIGNING_IDENTITY:?}"
[[ "$OUT" == /* && "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || fail 'Invalid output or team'
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail 'Apple Silicon Mac required'
HEAD="$(git rev-parse HEAD)"
[[ "$HEAD" == "${ILS_GIT_COMMIT:?}" ]] || fail 'Source snapshot changed'
[[ -z "$(git status --porcelain)" ]] || fail 'Production candidate requires clean tracked checkout'
[[ "$IDENTITY" == Apple\ Distribution:* || ( "$PLATFORM" == macos && "$IDENTITY" == 3rd\ Party\ Mac\ Developer\ Application:* ) ]] || fail 'Distribution certificate required'
[[ "$IDENTITY" == *"($TEAM)" ]] || fail 'Distribution identity team mismatch'
IDENTITIES="$(/usr/bin/security find-identity -v -p codesigning)"
/usr/bin/grep -Fq "\"$IDENTITY\"" <<<"$IDENTITIES" || fail 'Selected distribution identity unavailable'
python3 scripts/store_signing_preflight.py --require-profiles "$TEAM" --platform "$PLATFORM"
VERSION="$(python3 -c 'import re,pathlib; print(re.findall(r"^\s*MARKETING_VERSION:\s*[\x27\x22]?([0-9]+\.[0-9]+\.[0-9]+)",pathlib.Path("project.yml").read_text(),re.M)[0])')"
BUILD="${ILS_BUILD_NUMBER:-$(git rev-list --count HEAD)}"
[[ "$BUILD" =~ ^[1-9][0-9]*$ && "${ILS_VERSION:-$VERSION}" == "$VERSION" ]] || fail 'Invalid version/build'
mkdir -p "$OUT"
[[ ! -e "$OUT/ils-result.json" && ! -e "$OUT/commerce-validation-result.json" && ! -e "$OUT/Clip.xcarchive" && ! -e "$OUT/store-export" && ! -e "$OUT/StoreExportOptions.plist" && ! -e "$OUT/StoreSigningPlan.json" ]] || fail 'Use a new candidate job'
SPEC=""
STAGE=""
cleanup() {
  local rc=$?
  [[ -z "$SPEC" ]] || rm -f -- "$SPEC"
  [[ -z "$STAGE" ]] || rm -rf -- "$STAGE"
  exit "$rc"
}
trap cleanup EXIT
export USER="$(id -un)" LOGNAME="$(id -un)"
event '{"stage":"preflight","state":"started","message":"Preparing isolated Production configuration"}'
INSTALLER=""
if [[ "$PLATFORM" == macos ]]; then
  INSTALLER="$(python3 scripts/store_signing_preflight.py --installer-team "$TEAM")"
  [[ -n "$INSTALLER" ]] || fail 'Matching Mac Installer Distribution identity unavailable'
fi
PLAN="$OUT/StoreSigningPlan.json"
FINGERPRINT_ARGS=()
if [[ -n "${ILS_APPLE_SIGNING_FINGERPRINT:-}" ]]; then FINGERPRINT_ARGS=(--fingerprint "$ILS_APPLE_SIGNING_FINGERPRINT"); fi
if [[ "${ILS_VARIANT:-}" == commerce-validation && ${#FINGERPRINT_ARGS[@]} -eq 0 ]]; then fail "ILS commerce profile requires exact preflight certificate fingerprint"; fi
python3 scripts/store_signing_preflight.py --write-signing-plan "$PLAN" --team "$TEAM" --platform "$PLATFORM" --identity "$IDENTITY" ${FINGERPRINT_ARGS[@]+"${FINGERPRINT_ARGS[@]}"}
if [[ -n "$COMMERCE" ]]; then
  python3 scripts/prepare_capture_extensions.py --environment Production
else
  python3 scripts/prepare_capture_extensions.py --environment Production --store-candidate
fi
SPEC="$(mktemp "$ROOT/.clip-extension-build.XXXXXXXX")"
mv "$SPEC" "$SPEC.yml"; SPEC="$SPEC.yml"
cp GeneratedExtensions/project.yml "$SPEC"
python3 scripts/store_signing_preflight.py --apply-signing-plan "$SPEC" --plan "$PLAN"
xcodegen generate --spec "$SPEC"
ARCHIVE="$OUT/Clip.xcarchive"
EXPORT="$OUT/store-export"
OPTIONS="$OUT/StoreExportOptions.plist"
python3 scripts/store_signing_preflight.py --write-options "$OPTIONS" --team "$TEAM" --identity "$IDENTITY" --installer "$INSTALLER" --plan "$PLAN"
event '{"stage":"archive","state":"started","message":"Archiving Production app with existing signing assets"}'
# Manual signing pins each target to the exact existing local Store profile and
# common distribution certificate. Never create/update profiles or register devices here.
xcodebuild -project ioant-Clip.xcodeproj -scheme "$SCHEME" -configuration Release \
  -destination "$DEST" -archivePath "$ARCHIVE" -derivedDataPath "$OUT/DerivedData" \
  "DEVELOPMENT_TEAM=$TEAM" "MARKETING_VERSION=$VERSION" "CURRENT_PROJECT_VERSION=$BUILD" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES archive >"$OUT/xcodebuild.log" 2>&1 || { tail -n 40 "$OUT/xcodebuild.log" >&2; fail 'Archive failed'; }
event '{"stage":"export","state":"started","message":"Exporting App Store candidate locally, no upload"}'
if [[ "$PLATFORM" == macos ]]; then
  # The signed archive is already distribution-ready. Keep component creation
  # and installer signing separate so a failure never replays the archive.
  python3 scripts/package-macos-store-candidate.py --archive "$ARCHIVE" --output "$OUT" \
    --team "$TEAM" --version "$VERSION" --build "$BUILD" --identity "$IDENTITY" \
    --plan "$PLAN" --installer "$INSTALLER" ${VERIFY_ARGS[@]+"${VERIFY_ARGS[@]}"}
else
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" -exportOptionsPlist "$OPTIONS" >"$OUT/xcode-export.log" 2>&1 || { tail -n 40 "$OUT/xcode-export.log" >&2; fail 'Export failed'; }
fi
event '{"stage":"validate","state":"started","message":"Validating exported distribution artifact"}'
shopt -s nullglob
STAGE="$(mktemp -d "$OUT/.clip-store-verify.XXXXXXXX")"
if [[ "$PLATFORM" == macos ]]; then
  artifacts=("$EXPORT"/*.pkg)
  (( ${#artifacts[@]} == 1 )) || fail 'Expected one Store PKG'
  ARTIFACT="${artifacts[0]}"
  /usr/sbin/pkgutil --check-signature "$ARTIFACT" >"$OUT/pkg-signature.log"
  /usr/bin/grep -Fq "$INSTALLER" "$OUT/pkg-signature.log" || fail 'Installer certificate mismatch'
  /usr/sbin/pkgutil --expand-full "$ARTIFACT" "$STAGE/expanded"
  APP="$(python3 scripts/store_signing_preflight.py --find-app "$STAGE/expanded" --platform macos)"
else
  artifacts=("$EXPORT"/*.ipa)
  (( ${#artifacts[@]} == 1 )) || fail 'Expected one Store IPA'
  ARTIFACT="${artifacts[0]}"
  /usr/bin/ditto -x -k "$ARTIFACT" "$STAGE"
  APP="$(python3 scripts/store_signing_preflight.py --find-app "$STAGE/Payload" --platform ios)"
fi
python3 scripts/ils-verify-package.py "$MODE" "$APP" "$TEAM" "$VERSION" "$BUILD" "$IDENTITY" "$PLAN" ${VERIFY_ARGS[@]+"${VERIFY_ARGS[@]}"}
python3 scripts/test_app_icons.py "$APP"
python3 scripts/test_localization.py "$APP"
python3 scripts/store_signing_preflight.py --write-result "$OUT/$RESULT_NAME" --artifact "$ARTIFACT" --platform "$PLATFORM" --version "$VERSION" --build "$BUILD" ${VERIFY_ARGS[@]+"${VERIFY_ARGS[@]}"}
event '{"stage":"complete","state":"succeeded","message":"Verified local Store candidate; not uploaded or published"}'
