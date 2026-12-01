#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
PLATFORM="${1:-macOS}"
case "$PLATFORM" in
    macOS|iOS) ;;
    *) echo "Expected macOS or iOS" >&2; exit 2;;
esac
# Core policy already passed; run platform-specific transaction tests only.
# The isolated host is generated in a temporary folder, never the daily Xcode project.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/clip-commerce.XXXXXXXX")"
OWNED_DEVICE=""
cleanup() {
    local rc=$?
    trap - EXIT
    if [[ -n "$OWNED_DEVICE" ]]; then
        xcrun simctl shutdown "$OWNED_DEVICE" >/dev/null 2>&1 || true
        if ! xcrun simctl delete "$OWNED_DEVICE"; then
            echo "STOREKIT_CLEANUP_FAILED owned simulator $OWNED_DEVICE" >&2
            rc=1
        else
            echo "STOREKIT_CLEANUP_PASS owned simulator $OWNED_DEVICE"
        fi
    fi
    rm -rf -- "$WORK"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cp App/Features/Settings/ClipPurchaseController.swift Sources/ClipCore/Commerce/ClipPurchasePolicy.swift "$WORK/"
cp -R Tests/StoreKitHarness "$WORK/Harness"
export USER="$(id -un)" LOGNAME="$(id -un)"
python3 - "$WORK" "$PLATFORM" <<'PY'
import json, pathlib, sys, plistlib
root=pathlib.Path(sys.argv[1])
platform=sys.argv[2]
(root/'HarnessInfo.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundleName':'$(PRODUCT_NAME)','CFBundlePackageType':'APPL','CFBundleShortVersionString':'1.0','CFBundleVersion':'1','ClipStoreProductID':'com.ioant.clip.pro.lifetime'}))
spec={"name":"ClipCommerceHarness","options":{"deploymentTarget":{"macOS":"14.0"}},"settings":{"base":{"SWIFT_VERSION":"5.0","GENERATE_INFOPLIST_FILE":"YES","CODE_SIGN_STYLE":"Manual","CODE_SIGN_IDENTITY":"-","DEVELOPMENT_TEAM":"","ENABLE_HARDENED_RUNTIME":"NO"}},"targets":{
"ClipCommerceHarness":{"type":"application","platform":"macOS","sources":["ClipPurchaseController.swift","ClipPurchasePolicy.swift","Harness/CommerceHarnessApp.swift",{"path":"Harness/ClipCommerce.storekit","buildPhase":"resources"}],"settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":"com.ioant.clip.commerce-harness","INFOPLIST_FILE":"HarnessInfo.plist","GENERATE_INFOPLIST_FILE":"NO","ENABLE_TESTABILITY":"YES"}}},
"ClipCommerceHarnessTests":{"type":"bundle.unit-test","platform":"macOS","sources":["Harness/CommerceStoreKitTests.swift"],"dependencies":[{"target":"ClipCommerceHarness"}],"settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":"com.ioant.clip.commerce-harness.tests","TEST_HOST":"$(BUILT_PRODUCTS_DIR)/ClipCommerceHarness.app/Contents/MacOS/ClipCommerceHarness","BUNDLE_LOADER":"$(TEST_HOST)"}}}},
"schemes":{"ClipCommerceHarness":{"build":{"targets":{"ClipCommerceHarness":"all"}},"test":{"targets":["ClipCommerceHarnessTests"],"config":"Debug"},"run":{"config":"Debug","storeKitConfiguration":"Harness/ClipCommerce.storekit"}}}}
if platform == "iOS":
    spec["options"]["deploymentTarget"]={"iOS":"17.0"}
    for target in spec["targets"].values():
        target["platform"]="iOS"
    app=spec["targets"]["ClipCommerceHarness"]["settings"]["base"]
    app["TARGETED_DEVICE_FAMILY"]="1,2"
    test=spec["targets"]["ClipCommerceHarnessTests"]["settings"]["base"]
    test["TEST_HOST"]="$(BUILT_PRODUCTS_DIR)/ClipCommerceHarness.app/ClipCommerceHarness"
    info=plistlib.loads((root/"HarnessInfo.plist").read_bytes())
    info["UILaunchScreen"]={}
    (root/"HarnessInfo.plist").write_bytes(plistlib.dumps(info))
(root/"project.yml").write_text(json.dumps(spec))
PY
(cd "$WORK" && xcodegen generate --spec project.yml)
python3 - "$WORK" <<'PYSCHEME'
import pathlib, sys, xml.etree.ElementTree as ET
root=pathlib.Path(sys.argv[1])
scheme=root/"ClipCommerceHarness.xcodeproj/xcshareddata/xcschemes/ClipCommerceHarness.xcscheme"
tree=ET.parse(scheme)
launch=tree.getroot().find("LaunchAction")
assert launch is not None
node=launch.find("StoreKitConfigurationFileReference")
if node is None:
    node=ET.SubElement(launch,"StoreKitConfigurationFileReference")
# Scheme paths are relative to the project container, not the bundle.
node.set("identifier","../../Harness/ClipCommerce.storekit")
tree.write(scheme,encoding="utf-8",xml_declaration=True)
print("STOREKIT_PREFLIGHT scheme points to isolated local configuration",flush=True)
PYSCHEME
xcodebuild -version
sw_vers
# Use only a newly created, dedicated simulator. Never run against daily
# devices or reuse the daily Clip application identity.
DESTINATION='platform=macOS,arch=arm64'
if [[ "$PLATFORM" == iOS ]]; then
    DEVICE_ARGS="$(python3 - <<'PYDEVICE'
import json,subprocess
data=json.loads(subprocess.check_output(["xcrun","simctl","list","-j"]))
runtimes=[r for r in data["runtimes"] if r.get("isAvailable") and r["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")]
if not runtimes: raise SystemExit("No available iOS runtime")
runtime=max(runtimes,key=lambda r:tuple(map(int,r["version"].split("."))))
phones=[d for d in data["devicetypes"] if d["name"].startswith("iPhone ") and d.get("productFamily")=="iPhone"]
preferred=next((d for d in phones if d["name"]=="iPhone 18 Pro"),None)
if not preferred: preferred=next((d for d in phones if d["name"]=="iPhone 17 Pro"),None)
if not preferred: raise SystemExit("No designated compatible test phone type")
print(preferred["identifier"],runtime["identifier"])
PYDEVICE
)"
    read -r DEVICE_TYPE RUNTIME <<< "$DEVICE_ARGS"
    OWNED_DEVICE="$(xcrun simctl create "Clip-Commerce-Isolated-$(uuidgen)" "$DEVICE_TYPE" "$RUNTIME")"
    [[ "$OWNED_DEVICE" =~ ^[0-9A-Fa-f-]{36}$ ]] || { OWNED_DEVICE=""; echo "Invalid simulator receipt" >&2; exit 1; }
    echo "STOREKIT_OWNED_SIMULATOR $OWNED_DEVICE"
    xcrun simctl boot "$OWNED_DEVICE"
    xcrun simctl bootstatus "$OWNED_DEVICE" -b
    DESTINATION="platform=iOS Simulator,id=$OWNED_DEVICE"
fi
xcodebuild -project "$WORK/ClipCommerceHarness.xcodeproj" -scheme ClipCommerceHarness -destination "$DESTINATION" -derivedDataPath "$WORK/DerivedData" -parallel-testing-enabled NO test >"$WORK/test.log" 2>&1 || { grep -E 'STOREKIT_STAGE|error:|Test Case|TEST FAILED' "$WORK/test.log" | tail -n 60 || true; tail -n 35 "$WORK/test.log"; exit 1; }
grep -E 'STOREKIT_STAGE|PASS:|Test Case|TEST SUCCEEDED|Executed [0-9]+ tests?' "$WORK/test.log" || true
