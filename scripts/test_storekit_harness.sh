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
OWNED_NAME=""
cleanup() {
    local rc=$?
    trap - EXIT
    if [[ -n "$OWNED_DEVICE" ]]; then
        if python3 scripts/commerce_simulator.py verify "$OWNED_DEVICE" "$OWNED_NAME"; then
            xcrun simctl shutdown "$OWNED_DEVICE" >/dev/null 2>&1 || true
            if ! xcrun simctl delete "$OWNED_DEVICE"; then
                echo "STOREKIT_CLEANUP_FAILED owned simulator $OWNED_DEVICE" >&2
                rc=1
            else
                echo "STOREKIT_CLEANUP_PASS owned simulator $OWNED_DEVICE"
            fi
        else
            echo "STOREKIT_CLEANUP_UNVERIFIED $OWNED_DEVICE; no deletion attempted" >&2
            rc=1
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
    spec["targets"]["ClipCommerceHarnessUITests"]={
        "type":"bundle.ui-testing",
        "platform":"iOS",
        "sources":[
            "Harness/CommerceStoreKitUITests.swift",
            {"path":"Harness/ClipCommerce.storekit","buildPhase":"resources"}
        ],
        "dependencies":[{"target":"ClipCommerceHarness"}],
        "settings":{"base":{
            "PRODUCT_BUNDLE_IDENTIFIER":"com.ioant.clip.commerce-harness.uitests",
            "TEST_TARGET_NAME":"ClipCommerceHarness",
            "TARGETED_DEVICE_FAMILY":"1,2"
        }}
    }
    spec["schemes"]["ClipCommerceHarness"]["test"]["targets"].append("ClipCommerceHarnessUITests")
    test=spec["targets"]["ClipCommerceHarnessTests"]["settings"]["base"]
    test["TEST_HOST"]="$(BUILT_PRODUCTS_DIR)/ClipCommerceHarness.app/ClipCommerceHarness"
    info=plistlib.loads((root/"HarnessInfo.plist").read_bytes())
    info["UILaunchScreen"]={}
    (root/"HarnessInfo.plist").write_bytes(plistlib.dumps(info))
else:
    spec["targets"]["ClipCommerceHarnessUITests"]={
        "type":"bundle.ui-testing",
        "platform":"macOS",
        "sources":[
            "Harness/CommerceStoreKitUITests.swift",
            {"path":"Harness/ClipCommerce.storekit","buildPhase":"resources"}
        ],
        "dependencies":[{"target":"ClipCommerceHarness"}],
        "settings":{"base":{
            "PRODUCT_BUNDLE_IDENTIFIER":"com.ioant.clip.commerce-harness.uitests",
            "TEST_TARGET_NAME":"ClipCommerceHarness"
        }}
    }
    spec["schemes"]["ClipCommerceHarness"]["test"]["targets"].append("ClipCommerceHarnessUITests")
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
test_action=tree.getroot().find("TestAction")
assert test_action is not None
test_node=test_action.find("StoreKitConfigurationFileReference")
if test_node is None:
    test_node=ET.SubElement(test_action,"StoreKitConfigurationFileReference")
test_node.set("identifier","../../Harness/ClipCommerce.storekit")
tree.write(scheme,encoding="utf-8",xml_declaration=True)
print("STOREKIT_PREFLIGHT scheme points to isolated local configuration",flush=True)
PYSCHEME
xcodebuild -version
sw_vers
python3 scripts/test_commerce_stage.py
# Compile the isolated harness before creating a simulator. This isolates
# compiler failures from boot and XCTest transaction failures.
DESTINATION='platform=macOS,arch=arm64'
BUILD_DESTINATION="$DESTINATION"
if [[ "$PLATFORM" == iOS ]]; then BUILD_DESTINATION='generic/platform=iOS Simulator'; fi
COMMON=(-project "$WORK/ClipCommerceHarness.xcodeproj" -scheme ClipCommerceHarness -derivedDataPath "$WORK/DerivedData" -parallel-testing-enabled NO)
python3 scripts/run_commerce_stage.py build_for_testing 150 "$WORK/build.log" xcodebuild "${COMMON[@]}" -destination "$BUILD_DESTINATION" -destination-timeout 30 build-for-testing
echo "STOREKIT_STAGE build.products_ready"
# Use only a newly created, dedicated simulator. Never run against daily
# devices or reuse the daily Clip application identity.
if [[ "$PLATFORM" == iOS ]]; then
    python3 scripts/test_commerce_simulator.py
    DEVICE_ARGS="$(python3 scripts/commerce_simulator.py select)"
    read -r DEVICE_TYPE RUNTIME <<< "$DEVICE_ARGS"
    echo "STOREKIT_SIMULATOR_PAIR $DEVICE_TYPE $RUNTIME"
    OWNED_NAME="Clip-Commerce-Isolated-$(uuidgen)"
    # A failed command may print error text to stdout. Do not record it as a UDID.
    if ! CREATE_RECEIPT="$(xcrun simctl create "$OWNED_NAME" "$DEVICE_TYPE" "$RUNTIME")"; then
        echo "STOREKIT_SIMULATOR_CREATE_FAILED $CREATE_RECEIPT" >&2
        exit 1
    fi
    [[ "$CREATE_RECEIPT" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]] || {
        echo "Invalid create receipt; no simulator deletion attempted" >&2
        exit 1
    }
    OWNED_DEVICE="$CREATE_RECEIPT"
    python3 scripts/commerce_simulator.py verify "$OWNED_DEVICE" "$OWNED_NAME"
    echo "STOREKIT_OWNED_SIMULATOR $OWNED_DEVICE"
    python3 scripts/run_commerce_stage.py simulator_boot 120 "$WORK/boot.log" xcrun simctl boot "$OWNED_DEVICE"
    python3 scripts/run_commerce_stage.py simulator_ready 120 "$WORK/bootstatus.log" xcrun simctl bootstatus "$OWNED_DEVICE" -b
    DESTINATION="platform=iOS Simulator,id=$OWNED_DEVICE"
fi
echo "STOREKIT_STAGE transaction_execution.target $DESTINATION"
TEST_SELECTION=()
if [[ "$PLATFORM" == macOS ]]; then
    TEST_SELECTION=(-only-testing:ClipCommerceHarnessUITests)
fi
python3 scripts/run_commerce_stage.py transaction_execution 200 "$WORK/test.log" xcodebuild "${COMMON[@]}" -destination "$DESTINATION" -destination-timeout 30 -test-timeouts-enabled YES -default-test-execution-time-allowance 60 -maximum-test-execution-time-allowance 120 "${TEST_SELECTION[@]}" test-without-building
# Exit 0 alone is insufficient: require all transaction milestones.
if [[ "$PLATFORM" == iOS ]]; then
    PROOFS=('PASS: signed non-consumable purchase restored from currentEntitlements' 'PASS: automatic restore with fresh controller' 'PASS: explicit AppStore.sync restore' 'PASS: refund removes Pro entitlement' 'PASS: restore without valid purchase remains Free' 'PASS: app UI purchase button completes StoreKit purchase')
else
    PROOFS=('PASS: app UI purchase button completes StoreKit purchase')
fi
for proof in "${PROOFS[@]}"; do
    grep -Fq "$proof" "$WORK/test.log" || { echo "STOREKIT_MISSING_PROOF $proof" >&2; exit 1; }
done
echo "STOREKIT_STAGE all_transaction_proofs_present"
