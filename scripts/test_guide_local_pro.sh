#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test_usage_guide.py
bash scripts/test_theme_preferences.sh
swift test --filter ClipCommerceTests
python3 scripts/test_purchase_paywall.py
python3 scripts/test_localization.py
python3 - <<'PY'
import pathlib,plistlib
for path in ["Config/CloudKitReview-Info.plist","Config/CloudKitProduction-Info.plist"]:
    assert plistlib.loads(pathlib.Path(path).read_bytes())["ClipStoreProductID"]=="com.ioant.clip.pro.lifetime"
s=pathlib.Path("App/Features/Library/LocalLibraryStore.swift").read_text()
assert "localProTestEnabled ? .pro : (signedPurchaseAccess == .notConfigured ? .free : signedPurchaseAccess)" in s
assert "(try? db.hasLocalProTestClip()) == true" in s
print("PASS: configured StoreKit product and revocable local test entitlement")
PY
