#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_localization.py
swift test --filter ClipCommerceTests
# The isolated host is generated in a temporary folder, never the daily Xcode project.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/clip-commerce.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cp App/Features/Settings/ClipPurchaseController.swift Sources/ClipCore/Commerce/ClipPurchasePolicy.swift "$WORK/"
cp -R Tests/StoreKitHarness "$WORK/Harness"
export USER="$(id -un)" LOGNAME="$(id -un)"
python3 - "$WORK" <<'PY'
import json, pathlib, sys, plistlib
root=pathlib.Path(sys.argv[1])
(root/'HarnessInfo.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier':'$(PRODUCT_BUNDLE_IDENTIFIER)','CFBundleExecutable':'$(EXECUTABLE_NAME)','CFBundleName':'$(PRODUCT_NAME)','CFBundlePackageType':'APPL','CFBundleShortVersionString':'1.0','CFBundleVersion':'1','ClipStoreProductID':'com.ioant.clip.pro.lifetime'}))
spec={"name":"ClipCommerceHarness","options":{"deploymentTarget":{"macOS":"14.0"}},"settings":{"base":{"SWIFT_VERSION":"5.0","GENERATE_INFOPLIST_FILE":"YES","CODE_SIGN_STYLE":"Manual","CODE_SIGN_IDENTITY":"-","DEVELOPMENT_TEAM":"","ENABLE_HARDENED_RUNTIME":"NO"}},"targets":{
"ClipCommerceHarness":{"type":"application","platform":"macOS","sources":["ClipPurchaseController.swift","ClipPurchasePolicy.swift","Harness/CommerceHarnessApp.swift",{"path":"Harness/ClipCommerce.storekit","buildPhase":"resources"}],"settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":"com.ioant.clip.commerce-harness","INFOPLIST_FILE":"HarnessInfo.plist","GENERATE_INFOPLIST_FILE":"NO","ENABLE_TESTABILITY":"YES"}}},
"ClipCommerceHarnessTests":{"type":"bundle.unit-test","platform":"macOS","sources":["Harness/CommerceStoreKitTests.swift"],"dependencies":[{"target":"ClipCommerceHarness"}],"settings":{"base":{"PRODUCT_BUNDLE_IDENTIFIER":"com.ioant.clip.commerce-harness.tests","TEST_HOST":"$(BUILT_PRODUCTS_DIR)/ClipCommerceHarness.app/Contents/MacOS/ClipCommerceHarness","BUNDLE_LOADER":"$(TEST_HOST)"}}}},
"schemes":{"ClipCommerceHarness":{"build":{"targets":{"ClipCommerceHarness":"all"}},"test":{"targets":["ClipCommerceHarnessTests"],"config":"Debug"},"run":{"config":"Debug","storeKitConfiguration":"Harness/ClipCommerce.storekit"}}}}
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
# No simulator, no daily app installation, no external Apple credentials.
xcodebuild -project "$WORK/ClipCommerceHarness.xcodeproj" -scheme ClipCommerceHarness -destination 'platform=macOS,arch=arm64' -derivedDataPath "$WORK/DerivedData" -parallel-testing-enabled NO test >"$WORK/test.log" 2>&1 || { grep -E 'STOREKIT_STAGE|error:|Test Case|TEST FAILED' "$WORK/test.log" | tail -n 60 || true; tail -n 35 "$WORK/test.log"; exit 1; }
grep -E 'STOREKIT_STAGE|PASS:|Test Case|TEST SUCCEEDED|Executed [0-9]+ tests?' "$WORK/test.log" || true
